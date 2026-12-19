#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/json/json_writer.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "chrome/browser/download/download_prefs.h"
#include "chrome/browser/printing/print_view_manager_common.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/browser/spellchecker/spellcheck_factory.h"
#include "chrome/browser/spellchecker/spellcheck_service.h"
#include "components/download/public/common/download_url_parameters.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "components/shared_highlighting/core/common/disabled_sites.h"
#include "components/shared_highlighting/core/common/fragment_directives_utils.h"
#include "components/shared_highlighting/core/common/shared_highlighting_metrics.h"
#include "components/spellcheck/browser/spellcheck_platform.h"
#include "components/spellcheck/common/spellcheck_features.h"
#include "components/spellcheck/spellcheck_buildflags.h"
#include "content/public/browser/browser_context.h"
#include "content/public/browser/download_manager.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/isolated_world_ids.h"
#include "content/public/common/referrer.h"
#include "content/public/common/url_constants.h"
#include "mojo/public/cpp/bindings/remote.h"
#include "net/traffic_annotation/network_traffic_annotation.h"
#include "printing/buildflags/buildflags.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "services/service_manager/public/cpp/interface_provider.h"
#include "third_party/blink/public/common/context_menu_data/context_menu_data.h"
#include "third_party/blink/public/common/context_menu_data/edit_flags.h"
#include "third_party/blink/public/mojom/context_menu/context_menu.mojom-shared.h"
#include "third_party/blink/public/mojom/frame/media_player_action.mojom.h"
#include "third_party/blink/public/mojom/link_to_text/link_to_text.mojom.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "ui/base/page_transition_types.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/geometry/point.h"
#include "ui/gfx/geometry/size.h"
#include "url/gurl.h"
#include <cstdlib>
#include <string>
#include <utility>

namespace riarc::sdk {
namespace {

bool IsAllowedSaveLinkURL(const GURL &url) {
	return url.is_valid() &&
		   (url.SchemeIsHTTPOrHTTPS() || url.SchemeIsFile() || url.SchemeIs("data"));
}

bool IsViewSourceEligible(const GURL &url) {
	return url.is_valid() && !url.SchemeIs(content::kViewSourceScheme);
}

} // namespace

const ri_context_menu_item *
MarshalDynamicMenuItems(const std::vector<DynamicContextMenuItem> &items,
						std::deque<std::vector<ri_context_menu_item>> &storage) {
	if (items.empty())
		return nullptr;
	auto &out = storage.emplace_back();
	out.reserve(items.size());
	for (const auto &item : items) {
		ri_context_menu_item c_item{};
		c_item.command_id = item.command_id;
		c_item.type = item.type;
		c_item.label = item.label.c_str();
		c_item.enabled = item.enabled ? 1 : 0;
		c_item.checked = item.checked ? 1 : 0;
		c_item.icon_png = item.icon_png.empty() ? nullptr : item.icon_png.data();
		c_item.icon_png_size = item.icon_png.size();
		c_item.children = MarshalDynamicMenuItems(item.children, storage);
		c_item.child_count = item.children.size();
		out.push_back(c_item);
	}
	return out.data();
}

bool Tab::HandleContextMenu(content::RenderFrameHost &render_frame_host,
							const content::ContextMenuParams &params) {
	if (!Engine::Get().callback)
		return true;
	CancelActiveContextMenu();
	if (!platform::IsWebContentsViewAttached(contents_.get()))
		return true;

	const uint64_t request_id = Engine::Get().Next();
	active_context_menu_ = std::make_unique<ContextMenuRequest>();
	active_context_menu_->request_id = request_id;
	active_context_menu_->rfh_id = render_frame_host.GetGlobalId();
	active_context_menu_->document_epoch = document_epoch_;
	active_context_menu_->params = params;
	active_context_menu_->showing = true;
	contents_->SetShowingContextMenu(true);

	auto ext_menu = PopulatePageExtensionContextMenu(contents_.get(), &render_frame_host, params);
	if (!ext_menu.items.empty()) {
		std::function<void(const std::vector<DynamicContextMenuItem> &)> collect_ids =
			[&](const std::vector<DynamicContextMenuItem> &items) {
				for (const auto &item : items) {
					if (item.type != RI_CONTEXT_ITEM_SEPARATOR &&
						item.type != RI_CONTEXT_ITEM_SUBMENU) {
						active_context_menu_->dynamic_command_ids.insert(item.command_id);
					}
					if (!item.children.empty())
						collect_ids(item.children);
				}
			};
		collect_ids(ext_menu.items);
		active_context_menu_->dynamic_items = std::move(ext_menu.items);
		active_context_menu_->dynamic_executor = std::move(ext_menu.executor);
	}

	std::string provider_name;
	const bool can_search =
		!params.is_editable &&
		params.form_control_type != blink::mojom::FormControlType::kInputPassword &&
		ResolveSearchSelection(params.selection_text, &provider_name).is_valid();
	const bool can_look_up =
		!params.selection_text.empty() && params.link_url.is_empty() &&
		params.form_control_type != blink::mojom::FormControlType::kInputPassword &&
		platform::CanLookUpSelection(&render_frame_host);
	const bool can_link_to_highlight = CanCopyLinkToHighlight(render_frame_host, params);
#if BUILDFLAG(ENABLE_PRINTING)
	const bool can_print = !contents_->IsCrashed();
#else
	const bool can_print = false;
#endif
	const bool can_inspect = render_frame_host.IsRenderFrameLive();

	const bool is_video = params.media_type == blink::mojom::ContextMenuDataMediaType::kVideo;
	const bool is_audio = params.media_type == blink::mojom::ContextMenuDataMediaType::kAudio;
	const bool is_media = is_video || is_audio;
	const bool can_save_image = params.has_image_contents &&
								params.media_type == blink::mojom::ContextMenuDataMediaType::kImage;
	const bool can_copy_image = params.has_image_contents;
	const bool can_save_link = IsAllowedSaveLinkURL(params.link_url);
	const bool can_save_media = is_media &&
								(params.media_flags & blink::ContextMenuData::kMediaCanSave) != 0 &&
								params.src_url.is_valid();
	const bool tab_can_view_source =
		contents_->GetController().CanViewSource() &&
		!contents_->GetVisibleURL().SchemeIs(content::kViewSourceScheme);
	const bool can_view_source = tab_can_view_source && IsViewSourceEligible(params.page_url) &&
								 (!params.is_subframe || IsViewSourceEligible(params.frame_url));

	uint64_t flags = 0;
	if (params.is_editable)
		flags |= RI_CONTEXT_FLAG_EDITABLE;
	if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanUndo) != 0)
		flags |= RI_CONTEXT_FLAG_CAN_UNDO;
	if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanRedo) != 0)
		flags |= RI_CONTEXT_FLAG_CAN_REDO;
	if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanCut) != 0)
		flags |= RI_CONTEXT_FLAG_CAN_CUT;
	if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanCopy) != 0)
		flags |= RI_CONTEXT_FLAG_CAN_COPY;
	if ((params.edit_flags & blink::ContextMenuDataEditFlags::kCanPaste) != 0)
		flags |= RI_CONTEXT_FLAG_CAN_PASTE;
	if (CanOpenContextImage(params))
		flags |= RI_CONTEXT_FLAG_CAN_OPEN_IMAGE;
	if (can_look_up)
		flags |= RI_CONTEXT_FLAG_CAN_LOOK_UP;
	if (can_search)
		flags |= RI_CONTEXT_FLAG_CAN_SEARCH_WEB;
	if (can_link_to_highlight)
		flags |= RI_CONTEXT_FLAG_CAN_COPY_LINK_TO_HIGHLIGHT;
	if (can_print)
		flags |= RI_CONTEXT_FLAG_CAN_PRINT;
	if (can_inspect)
		flags |= RI_CONTEXT_FLAG_CAN_INSPECT;
	if (can_save_image)
		flags |= RI_CONTEXT_FLAG_CAN_SAVE_IMAGE;
	if (can_copy_image)
		flags |= RI_CONTEXT_FLAG_CAN_COPY_IMAGE;
	if (can_save_link)
		flags |= RI_CONTEXT_FLAG_CAN_SAVE_LINK;
	if (can_save_media)
		flags |= RI_CONTEXT_FLAG_CAN_SAVE_MEDIA;
	if (is_media)
		flags |= RI_CONTEXT_FLAG_IS_MEDIA;
	if (is_video)
		flags |= RI_CONTEXT_FLAG_MEDIA_IS_VIDEO;
	if (is_audio)
		flags |= RI_CONTEXT_FLAG_MEDIA_IS_AUDIO;
	if ((params.media_flags & blink::ContextMenuData::kMediaPaused) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_PAUSED;
	if ((params.media_flags & blink::ContextMenuData::kMediaMuted) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_MUTED;
	if ((params.media_flags & blink::ContextMenuData::kMediaLoop) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_LOOP;
	if ((params.media_flags & blink::ContextMenuData::kMediaControls) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_CONTROLS;
	if ((params.media_flags & blink::ContextMenuData::kMediaCanLoop) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_CAN_LOOP;
	if ((params.media_flags & blink::ContextMenuData::kMediaCanToggleControls) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_CAN_TOGGLE_CONTROLS;
	if ((params.media_flags & blink::ContextMenuData::kMediaCanPictureInPicture) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_CAN_PIP;
	if ((params.media_flags & blink::ContextMenuData::kMediaPictureInPicture) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_IS_PIP;
	if ((params.media_flags & blink::ContextMenuData::kMediaInError) != 0)
		flags |= RI_CONTEXT_FLAG_MEDIA_IN_ERROR;
	if (params.is_subframe)
		flags |= RI_CONTEXT_FLAG_IS_SUBFRAME;
	if (can_view_source)
		flags |= RI_CONTEXT_FLAG_CAN_VIEW_SOURCE;
	if (params.spellcheck_enabled)
		flags |= RI_CONTEXT_FLAG_SPELLCHECK_ENABLED;

	ri_context_menu_data data{};
	data.x = params.x;
	data.y = params.y;
	data.flags = flags;
	data.struct_size = sizeof(ri_context_menu_data);

	PendingEvent event{RI_CONTEXT_MENU_REQUESTED, profile_, id_, 0, request_id, RI_OK, {}, {}};
	event.context_menu_data = data;
	event.context_menu_link_url = params.link_url.is_valid() ? params.link_url.spec() : "";
	event.context_menu_src_url = params.src_url.is_valid() ? params.src_url.spec() : "";
	event.context_menu_selection = base::UTF16ToUTF8(params.selection_text);
	event.context_menu_search_provider = std::move(provider_name);
	event.context_menu_dynamic_items = active_context_menu_->dynamic_items;
	event.context_menu_page_url = params.page_url.is_valid() ? params.page_url.spec() : "";
	event.context_menu_frame_url = params.frame_url.is_valid() ? params.frame_url.spec() : "";
	event.context_menu_misspelled_word = base::UTF16ToUTF8(params.misspelled_word);
	event.context_menu_dictionary_suggestions.reserve(params.dictionary_suggestions.size());
	for (const auto &suggestion : params.dictionary_suggestions) {
		event.context_menu_dictionary_suggestions.push_back(base::UTF16ToUTF8(suggestion));
	}
	event.document_epoch = document_epoch_;
	Engine::Get().Emit(std::move(event));
	return true;
}

void Tab::FinishContextMenu(bool link_followed) {
	if (active_context_menu_) {
		if (active_context_menu_->showing) {
			active_context_menu_->showing = false;
			contents_->SetShowingContextMenu(false);
			GURL link = link_followed ? active_context_menu_->params.link_url : GURL();
			contents_->NotifyContextMenuClosed(link);
		}
		active_context_menu_.reset();
	}
}

void Tab::CancelActiveContextMenu() {
	FinishContextMenu(false);
}

bool Tab::HasContextMenuRequest(uint64_t request_id, uint64_t document_epoch) const {
	return active_context_menu_ && active_context_menu_->request_id == request_id &&
		   document_epoch_ == document_epoch;
}

bool Tab::CanOpenContextImage(const content::ContextMenuParams &params) {
	return params.media_type == blink::mojom::ContextMenuDataMediaType::kImage &&
		   params.src_url.is_valid() && !params.src_url.SchemeIs(content::kChromeUIScheme);
}

bool Tab::CanCopyLinkToHighlight(content::RenderFrameHost &rfh,
								 const content::ContextMenuParams &params) const {
	return !params.selection_text.empty() && !params.is_editable &&
		   &rfh == contents_->GetPrimaryMainFrame() && params.page_url.SchemeIsHTTPOrHTTPS() &&
		   shared_highlighting::ShouldOfferLinkToText(params.page_url);
}

GURL Tab::ResolveSearchSelection(const std::u16string &selection,
								 std::string *out_provider_name) const {
	std::u16string trimmed;
	base::TrimWhitespace(selection, base::TRIM_ALL, &trimmed);
	if (trimmed.empty())
		return GURL();
	auto *profile_ptr = Profile::FromBrowserContext(contents_->GetBrowserContext());
	auto *service = profile_ptr ? TemplateURLServiceFactory::GetForProfile(profile_ptr) : nullptr;
	const TemplateURL *provider = service ? service->GetDefaultSearchProvider() : nullptr;
	if (!provider)
		return GURL();
	if (out_provider_name)
		*out_provider_name = base::UTF16ToUTF8(provider->short_name());
	return service->GenerateSearchURLForDefaultSearchProvider(trimmed);
}

content::RenderFrameHost *Tab::ValidateContextMenuRequest(uint64_t request_id,
														  ri_status *out_status) {
	if (!active_context_menu_ || active_context_menu_->request_id != request_id ||
		active_context_menu_->document_epoch != document_epoch_) {
		*out_status = RI_CANCELLED;
		return nullptr;
	}
	auto *rfh = content::RenderFrameHost::FromID(active_context_menu_->rfh_id);
	if (!rfh || !rfh->IsRenderFrameLive()) {
		CancelActiveContextMenu();
		*out_status = RI_CANCELLED;
		return nullptr;
	}
	*out_status = RI_OK;
	return rfh;
}

content::NavigationController::LoadURLParams
Tab::ContextMenuNavigation(const GURL &url, const content::ContextMenuParams &params,
						   content::RenderFrameHost &frame, WindowOpenDisposition disposition) {
	const auto id = frame.GetGlobalId();
	auto referrer = content::Referrer::SanitizeForRequest(
		url, content::Referrer(params.frame_url.GetAsReferrer(), params.referrer_policy));
	auto navigation = content::OpenURLParams::CreateBrowserInitiated(
		url, disposition, ui::PAGE_TRANSITION_LINK, referrer,
		/*started_from_context_menu=*/true);
	navigation.source_render_process_id = id.child_id.value();
	navigation.source_render_frame_id = id.frame_routing_id;
	navigation.initiator_process_id = id.child_id.value();
	navigation.initiator_frame_token = frame.GetFrameToken();
	navigation.initiator_origin = params.frame_origin;
	navigation.source_site_instance = frame.GetSiteInstance();
	return content::NavigationController::LoadURLParams(navigation);
}

ri_status Tab::ContextMenuExecute(uint64_t request_id, ri_context_menu_action action,
								  int32_t dynamic_command_id, ri_handle *out_tab) {
	ri_status validation = RI_OK;
	auto *rfh = ValidateContextMenuRequest(request_id, &validation);
	if (!rfh)
		return validation;

	if (action == RI_CONTEXT_ACTION_DYNAMIC) {
		if (!active_context_menu_->dynamic_command_ids.contains(dynamic_command_id) ||
			!active_context_menu_->dynamic_executor) {
			return RI_INVALID_ARGUMENT;
		}
		if (out_tab)
			*out_tab = id_;
		const bool handled = active_context_menu_->dynamic_executor(dynamic_command_id, out_tab);
		FinishContextMenu(false);
		return handled ? RI_OK : RI_FAILED;
	}

	const auto &params = active_context_menu_->params;
	bool link_followed = false;

	switch (action) {
	case RI_CONTEXT_ACTION_BACK: {
		auto &controller = contents_->GetController();
		if (controller.CanGoBack()) {
			controller.GoBack();
		}
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_FORWARD: {
		auto &controller = contents_->GetController();
		if (controller.CanGoForward()) {
			controller.GoForward();
		}
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_RELOAD: {
		contents_->GetController().Reload(content::ReloadType::NORMAL, false);
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_OPEN_LINK_CURRENT_TAB: {
		if (!params.link_url.is_valid())
			return RI_NOT_READY;
		auto navigation = ContextMenuNavigation(params.link_url, params, *rfh,
												WindowOpenDisposition::CURRENT_TAB);
		// Starting navigation invalidates the active request synchronously.
		FinishContextMenu(true);
		contents_->GetController().LoadURLWithParams(navigation);
		if (out_tab)
			*out_tab = id_;
		return RI_OK;
	}
	case RI_CONTEXT_ACTION_OPEN_LINK_NEW_TAB:
	case RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB: {
		const bool open_image = action == RI_CONTEXT_ACTION_OPEN_IMAGE_NEW_TAB;
		const GURL &url = open_image ? params.src_url : params.link_url;
		if (open_image ? !CanOpenContextImage(params) : !url.is_valid())
			return RI_NOT_READY;
		if (!out_tab)
			return RI_INVALID_ARGUMENT;
		auto navigation =
			ContextMenuNavigation(url, params, *rfh, WindowOpenDisposition::NEW_BACKGROUND_TAB);
		const ri_handle new_id = OpenNewTab(navigation, rfh->GetSiteInstance());
		if (!new_id)
			return RI_NOT_READY;
		*out_tab = new_id;
		link_followed = !open_image;
		break;
	}
	case RI_CONTEXT_ACTION_COPY_LINK_ADDRESS: {
		const std::string text = params.unfiltered_link_url.is_valid()
									 ? params.unfiltered_link_url.spec()
									 : params.link_url.spec();
		platform::WriteClipboardText(text);
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_COPY_IMAGE_ADDRESS: {
		if (params.src_url.is_valid())
			platform::WriteClipboardText(params.src_url.spec());
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_LOOK_UP: {
		platform::LookUpSelection(rfh);
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_SEARCH_WEB: {
		if (!out_tab)
			return RI_INVALID_ARGUMENT;
		const GURL search_url = ResolveSearchSelection(params.selection_text, nullptr);
		if (!search_url.is_valid())
			return RI_NOT_READY;
		auto navigation = ContextMenuNavigation(search_url, params, *rfh,
												WindowOpenDisposition::NEW_FOREGROUND_TAB);
		const ri_handle new_id = OpenNewTab(navigation, rfh->GetSiteInstance());
		if (!new_id)
			return RI_NOT_READY;
		*out_tab = new_id;
		break;
	}
	case RI_CONTEXT_ACTION_COPY_LINK_TO_HIGHLIGHT: {
		if (!CanCopyLinkToHighlight(*rfh, params))
			return RI_NOT_READY;
		GURL base_url = shared_highlighting::RemoveFragmentSelectorDirectives(params.page_url);
		mojo::Remote<blink::mojom::TextFragmentReceiver> remote;
		rfh->GetRemoteInterfaces()->GetInterface(remote.BindNewPipeAndPassReceiver());
		auto *raw = remote.get();
		raw->RequestSelectorForSelection(base::BindOnce(
			[](mojo::Remote<blink::mojom::TextFragmentReceiver>, GURL target_url,
			   const std::string &selector, shared_highlighting::LinkGenerationError,
			   shared_highlighting::LinkGenerationReadyStatus) {
				if (selector.empty())
					return;
				GURL link = shared_highlighting::AppendSelectors(target_url, {selector});
				if (link.is_valid())
					platform::WriteClipboardText(link.spec());
			},
			std::move(remote), std::move(base_url)));
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_PRINT: {
#if BUILDFLAG(ENABLE_PRINTING)
		printing::StartPrint(contents_.get(), /*print_preview_disabled=*/true,
							 !params.selection_text.empty());
		if (out_tab)
			*out_tab = id_;
		break;
#else
		return RI_UNSUPPORTED;
#endif
	}
	case RI_CONTEXT_ACTION_INSPECT: {
		InspectElement(rfh, params.x, params.y);
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_UNDO:
		contents_->Undo();
		if (out_tab)
			*out_tab = id_;
		break;
	case RI_CONTEXT_ACTION_REDO:
		contents_->Redo();
		if (out_tab)
			*out_tab = id_;
		break;
	case RI_CONTEXT_ACTION_CUT:
		contents_->Cut();
		if (out_tab)
			*out_tab = id_;
		break;
	case RI_CONTEXT_ACTION_COPY:
		contents_->Copy();
		if (out_tab)
			*out_tab = id_;
		break;
	case RI_CONTEXT_ACTION_PASTE:
		contents_->Paste();
		if (out_tab)
			*out_tab = id_;
		break;
	case RI_CONTEXT_ACTION_PASTE_AND_MATCH_STYLE:
		contents_->PasteAndMatchStyle();
		if (out_tab)
			*out_tab = id_;
		break;
	case RI_CONTEXT_ACTION_DELETE:
		contents_->Delete();
		if (out_tab)
			*out_tab = id_;
		break;
	case RI_CONTEXT_ACTION_SELECT_ALL:
		contents_->SelectAll();
		if (out_tab)
			*out_tab = id_;
		break;
	case RI_CONTEXT_ACTION_SAVE_IMAGE_AS:
	case RI_CONTEXT_ACTION_SAVE_MEDIA_AS:
	case RI_CONTEXT_ACTION_SAVE_LINK_AS: {
		const bool is_link = action == RI_CONTEXT_ACTION_SAVE_LINK_AS;
		const GURL &url = is_link ? params.link_url : params.src_url;
		if (action == RI_CONTEXT_ACTION_SAVE_IMAGE_AS && !url.is_valid()) {
			rfh->SaveImageAt(params.x, params.y);
			if (out_tab)
				*out_tab = id_;
			break;
		}
		if (is_link ? !IsAllowedSaveLinkURL(url) : !url.is_valid())
			return RI_NOT_READY;
		auto *browser_context = contents_->GetBrowserContext();
		auto *download_manager = browser_context ? browser_context->GetDownloadManager() : nullptr;
		if (!download_manager)
			return RI_NOT_READY;
		auto dl_params = rfh->CreateDownloadUrlParameters(url, MISSING_TRAFFIC_ANNOTATION);
		if (!dl_params)
			return RI_FAILED;
		auto referrer = content::Referrer::SanitizeForRequest(
			url, content::Referrer(params.frame_url.GetAsReferrer(), params.referrer_policy));
		dl_params->set_referrer(referrer.url);
		dl_params->set_referrer_policy(
			content::Referrer::ReferrerPolicyForUrlRequest(referrer.policy));
		dl_params->set_referrer_encoding(params.frame_charset);
		if (!params.suggested_filename.empty())
			dl_params->set_suggested_name(params.suggested_filename);
		auto *dl_prefs = DownloadPrefs::FromBrowserContext(browser_context);
		dl_params->set_prompt(dl_prefs && dl_prefs->PromptForDownload());
		dl_params->set_download_source(download::DownloadSource::CONTEXT_MENU);
		download_manager->DownloadUrl(std::move(dl_params));
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_COPY_IMAGE: {
		if (!params.has_image_contents)
			return RI_NOT_READY;
		const char *test_pb = std::getenv("RIARC_TEST_PASTEBOARD_NAME");
		const bool test_pasteboard_active = test_pb && test_pb[0] != '\0';
		if (params.src_url.is_valid()) {
			contents_->DownloadImageInFrame(
				rfh->GetGlobalId(), params.src_url, /*is_favicon=*/false, gfx::Size(),
				/*max_bitmap_size=*/0, /*bypass_cache=*/false,
				base::BindOnce([](int /*id*/, int /*http_status_code*/, const GURL & /*image_url*/,
								  const std::vector<SkBitmap> &bitmaps,
								  const std::vector<gfx::Size> & /*sizes*/) {
					if (bitmaps.empty() || bitmaps[0].drawsNothing())
						return;
					auto png = gfx::PNGCodec::EncodeBGRASkBitmap(bitmaps[0], false);
					if (png && !png->empty()) {
						platform::WriteClipboardImage(*png);
					}
				}));
		} else if (!test_pasteboard_active) {
			rfh->CopyImageAt(params.x, params.y);
		} else {
			return RI_UNSUPPORTED;
		}
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_MEDIA_PLAY_PAUSE:
	case RI_CONTEXT_ACTION_MEDIA_MUTE: {
		const bool is_play_pause = action == RI_CONTEXT_ACTION_MEDIA_PLAY_PAUSE;
		const std::string script =
			"(function(x, y, isPlayPause) {"
			"  var els = document.elementsFromPoint(x, y);"
			"  for (var i = 0; i < els.length; ++i) {"
			"    var el = els[i];"
			"    if (el && (el.tagName === 'VIDEO' || el.tagName === 'AUDIO')) {"
			"      if (isPlayPause) { el.paused ? el.play() : el.pause(); }"
			"      else { el.muted = !el.muted; }"
			"      return true;"
			"    }"
			"  }"
			"  return false;"
			"})(" +
			std::to_string(params.x) + "," + std::to_string(params.y) + "," +
			(is_play_pause ? "true" : "false") + ");";
		rfh->ExecuteJavaScriptInIsolatedWorld(base::UTF8ToUTF16(script), base::NullCallback(),
											  content::ISOLATED_WORLD_ID_CONTENT_END);
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_MEDIA_LOOP: {
		const bool enable = (params.media_flags & blink::ContextMenuData::kMediaLoop) == 0;
		rfh->ExecuteMediaPlayerActionAtLocation(
			gfx::Point(params.x, params.y),
			blink::mojom::MediaPlayerAction(blink::mojom::MediaPlayerActionType::kLoop, enable));
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_MEDIA_CONTROLS: {
		const bool enable = (params.media_flags & blink::ContextMenuData::kMediaControls) == 0;
		rfh->ExecuteMediaPlayerActionAtLocation(
			gfx::Point(params.x, params.y),
			blink::mojom::MediaPlayerAction(blink::mojom::MediaPlayerActionType::kControls,
											enable));
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_MEDIA_TOGGLE_PIP: {
		const bool enable =
			(params.media_flags & blink::ContextMenuData::kMediaPictureInPicture) == 0;
		rfh->ExecuteMediaPlayerActionAtLocation(
			gfx::Point(params.x, params.y),
			blink::mojom::MediaPlayerAction(blink::mojom::MediaPlayerActionType::kPictureInPicture,
											enable));
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_OPEN_MEDIA_NEW_TAB: {
		if (!params.src_url.is_valid())
			return RI_NOT_READY;
		if (!out_tab)
			return RI_INVALID_ARGUMENT;
		auto navigation = ContextMenuNavigation(params.src_url, params, *rfh,
												WindowOpenDisposition::NEW_BACKGROUND_TAB);
		const ri_handle new_id = OpenNewTab(navigation, rfh->GetSiteInstance());
		if (!new_id)
			return RI_NOT_READY;
		*out_tab = new_id;
		break;
	}
	case RI_CONTEXT_ACTION_REPLACE_MISSPELLING: {
		if (dynamic_command_id < 0 ||
			static_cast<size_t>(dynamic_command_id) >= params.dictionary_suggestions.size()) {
			return RI_INVALID_ARGUMENT;
		}
		contents_->ReplaceMisspelling(
			params.dictionary_suggestions[static_cast<size_t>(dynamic_command_id)]);
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_ADD_TO_DICTIONARY: {
		if (params.misspelled_word.empty())
			return RI_NOT_READY;
		auto *browser_context = contents_->GetBrowserContext();
		auto *spellcheck =
			browser_context ? SpellcheckServiceFactory::GetForContext(browser_context) : nullptr;
		if (!spellcheck)
			return RI_NOT_READY;
		spellcheck->GetCustomDictionary()->AddWord(base::UTF16ToUTF8(params.misspelled_word));
#if BUILDFLAG(USE_BROWSER_SPELLCHECKER)
		if (spellcheck::UseBrowserSpellChecker()) {
			spellcheck_platform::AddWord(spellcheck->platform_spell_checker(),
										 params.misspelled_word);
		}
#endif
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_RELOAD_FRAME: {
		if (!params.is_subframe)
			return RI_NOT_READY;
		if (!rfh->Reload())
			return RI_NOT_READY;
		if (out_tab)
			*out_tab = id_;
		break;
	}
	case RI_CONTEXT_ACTION_VIEW_FRAME_SOURCE: {
		if (!out_tab)
			return RI_INVALID_ARGUMENT;
		if (!contents_->GetController().CanViewSource() ||
			contents_->GetVisibleURL().SchemeIs(content::kViewSourceScheme) ||
			!IsViewSourceEligible(params.frame_url)) {
			return RI_NOT_READY;
		}
		const GURL view_source_url(std::string(content::kViewSourceScheme) + ":" +
								   params.frame_url.spec());
		if (!view_source_url.is_valid())
			return RI_FAILED;
		auto navigation = ContextMenuNavigation(view_source_url, params, *rfh,
												WindowOpenDisposition::NEW_BACKGROUND_TAB);
		const ri_handle new_id = OpenNewTab(navigation, nullptr);
		if (!new_id)
			return RI_NOT_READY;
		*out_tab = new_id;
		break;
	}
	case RI_CONTEXT_ACTION_VIEW_PAGE_SOURCE: {
		if (!out_tab)
			return RI_INVALID_ARGUMENT;
		if (!contents_->GetController().CanViewSource() ||
			contents_->GetVisibleURL().SchemeIs(content::kViewSourceScheme) ||
			!IsViewSourceEligible(params.page_url)) {
			return RI_NOT_READY;
		}
		const GURL view_source_url(std::string(content::kViewSourceScheme) + ":" +
								   params.page_url.spec());
		if (!view_source_url.is_valid())
			return RI_FAILED;
		auto navigation = ContextMenuNavigation(view_source_url, params, *rfh,
												WindowOpenDisposition::NEW_BACKGROUND_TAB);
		const ri_handle new_id = OpenNewTab(navigation, nullptr);
		if (!new_id)
			return RI_NOT_READY;
		*out_tab = new_id;
		break;
	}
	default:
		return RI_INVALID_ARGUMENT;
	}

	FinishContextMenu(link_followed);
	return RI_OK;
}

ri_status Tab::ContextMenuDismiss(uint64_t request_id) {
	if (!active_context_menu_ || active_context_menu_->request_id != request_id) {
		return RI_CANCELLED;
	}
	FinishContextMenu(false);
	return RI_OK;
}

ri_status TabContextMenuExecute(ri_handle tab_id, uint64_t request_id,
								ri_context_menu_action action, int32_t dynamic_command_id,
								ri_handle *out_tab) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ContextMenuExecute(request_id, action, dynamic_command_id, out_tab);
}

ri_status TabContextMenuDismiss(ri_handle tab_id, uint64_t request_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ContextMenuDismiss(request_id);
}

} // namespace riarc::sdk
