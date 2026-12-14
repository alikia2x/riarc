#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/functional/bind.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/browser/browsing_data/chrome_browsing_data_remover_constants.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/media/webrtc/media_capture_devices_dispatcher.h"
#include "chrome/browser/profiles/profile.h"
#include "components/content_settings/core/browser/content_settings_utils.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/content_settings/core/browser/permission_settings_info.h"
#include "components/content_settings/core/browser/permission_settings_registry.h"
#include "components/content_settings/core/common/content_settings.h"
#include "components/content_settings/core/common/content_settings_constraints.h"
#include "components/content_settings/core/common/content_settings_types.h"
#include "components/content_settings/core/common/content_settings_utils.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/core/browser/history_types.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/permissions/permission_context_base.h"
#include "components/permissions/permission_prompt.h"
#include "components/permissions/permission_request.h"
#include "components/permissions/permission_request_manager.h"
#include "components/permissions/permission_uma_constants.h"
#include "components/permissions/request_type.h"
#include "components/permissions/resolvers/permission_prompt_options.h"
#include "content/public/browser/browsing_data_filter_builder.h"
#include "content/public/browser/browsing_data_remover.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "net/base/registry_controlled_domains/registry_controlled_domain.h"
#include "third_party/blink/public/mojom/mediastream/media_stream.mojom.h"
#include "url/gurl.h"
#include "url/origin.h"
#include <algorithm>
#include <array>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

constexpr std::array<ri_permission_type, 4> kManagedPermissionTypes = {
	RI_PERMISSION_GEOLOCATION,
	RI_PERMISSION_NOTIFICATIONS,
	RI_PERMISSION_AUDIO_CAPTURE,
	RI_PERMISSION_VIDEO_CAPTURE,
};

std::optional<ContentSettingsType> PermissionContentSettingType(ri_permission_type type) {
	switch (type) {
	case RI_PERMISSION_GEOLOCATION:
		return content_settings::GeolocationContentSettingsType();
	case RI_PERMISSION_NOTIFICATIONS:
		return ContentSettingsType::NOTIFICATIONS;
	case RI_PERMISSION_AUDIO_CAPTURE:
		return ContentSettingsType::MEDIASTREAM_MIC;
	case RI_PERMISSION_VIDEO_CAPTURE:
		return ContentSettingsType::MEDIASTREAM_CAMERA;
	default:
		return std::nullopt;
	}
}

std::optional<GURL> NormalizeOriginURL(const char *raw_origin) {
	if (!raw_origin)
		return std::nullopt;
	GURL parsed(raw_origin);
	if (!parsed.is_valid() || !parsed.SchemeIsHTTPOrHTTPS() || !parsed.has_host())
		return std::nullopt;
	return parsed.DeprecatedGetOriginAsURL();
}

ri_site_permission_setting ReadPermissionSetting(HostContentSettingsMap *settings_map,
												 const GURL &origin_url,
												 ContentSettingsType cs_type) {
	const auto *info = content_settings::PermissionSettingsRegistry::GetInstance()->Get(cs_type);
	if (!info)
		return RI_SITE_PERMISSION_ASK;
	const PermissionSetting setting =
		settings_map->GetPermissionSetting(origin_url, origin_url, cs_type);
	if (info->delegate().IsAnyPermissionAllowed(setting))
		return RI_SITE_PERMISSION_ALLOW;
	if (info->delegate().IsBlocked(setting))
		return RI_SITE_PERMISSION_BLOCK;
	return RI_SITE_PERMISSION_ASK;
}

void WritePermissionSetting(HostContentSettingsMap *settings_map, const GURL &origin_url,
							ContentSettingsType cs_type, std::optional<ContentSetting> setting,
							bool is_one_time) {
	const auto *info = content_settings::PermissionSettingsRegistry::GetInstance()->Get(cs_type);
	if (!info)
		return;
	if (!setting.has_value() || *setting == CONTENT_SETTING_DEFAULT ||
		*setting == CONTENT_SETTING_ASK) {
		settings_map->SetPermissionSettingDefaultScope(origin_url, origin_url, cs_type,
													   std::nullopt);
		return;
	}
	content_settings::ContentSettingConstraints constraints;
	if (is_one_time) {
		constraints.set_session_model(content_settings::mojom::SessionModel::ONE_TIME);
		if (content_settings::ShouldTypeExpireActively(cs_type)) {
			constraints.set_lifetime(permissions::kOneTimePermissionMaximumLifetime);
		}
	}
	settings_map->SetPermissionSettingDefaultScope(origin_url, origin_url, cs_type,
												   info->delegate().ToPermissionSetting(*setting),
												   constraints);
}

void ResetAllManagedPermissions(HostContentSettingsMap *settings_map, const GURL &origin_url) {
	if (!settings_map || !origin_url.is_valid())
		return;
	for (ri_permission_type type : kManagedPermissionTypes) {
		if (auto cs_type = PermissionContentSettingType(type)) {
			WritePermissionSetting(settings_map, origin_url, *cs_type, std::nullopt,
								   /*is_one_time=*/false);
		}
	}
}

ProfileLease *FindReadyProfileLease(ri_handle profile_id, ri_status *out_status) {
	auto &profiles = Engine::Get().profiles;
	auto it = profiles.find(profile_id);
	if (it == profiles.end()) {
		*out_status = RI_INVALID_HANDLE;
		return nullptr;
	}
	if (!it->second.profile) {
		*out_status = RI_NOT_READY;
		return nullptr;
	}
	*out_status = RI_OK;
	return &it->second;
}

void GrantMediaAccess(content::WebContents *contents, const content::MediaStreamRequest &request,
					  content::MediaResponseCallback callback,
					  const std::vector<ri_permission_type> &persist_types,
					  const std::vector<ri_permission_type> &allow_once_types) {
	HostContentSettingsMap *settings_map = nullptr;
	if (auto *profile_ptr = Profile::FromBrowserContext(contents->GetBrowserContext()))
		settings_map = HostContentSettingsMapFactory::GetForProfile(profile_ptr);
	if (settings_map && request.security_origin.is_valid()) {
		for (ri_permission_type type : persist_types) {
			if (auto cs_type = PermissionContentSettingType(type)) {
				WritePermissionSetting(settings_map, request.security_origin, *cs_type,
									   CONTENT_SETTING_ALLOW, /*is_one_time=*/false);
			}
		}
		for (ri_permission_type type : allow_once_types) {
			if (auto cs_type = PermissionContentSettingType(type)) {
				WritePermissionSetting(settings_map, request.security_origin, *cs_type,
									   CONTENT_SETTING_ALLOW, /*is_one_time=*/true);
			}
		}
	}
	MediaCaptureDevicesDispatcher::GetInstance()->ProcessMediaAccessRequest(
		contents, request, std::move(callback), nullptr);
}

bool ClearOriginBrowsingData(Profile *profile, const GURL &origin_url, uint64_t remove_mask) {
	auto *remover = profile->GetBrowsingDataRemover();
	if (!remover)
		return false;
	const url::Origin parsed_origin = url::Origin::Create(origin_url);
	if (!parsed_origin.opaque()) {
		auto origin_filter = content::BrowsingDataFilterBuilder::Create(
			content::BrowsingDataFilterBuilder::Mode::kDelete,
			content::BrowsingDataFilterBuilder::OriginMatchingMode::kOriginAndThirdParty);
		origin_filter->AddOrigin(parsed_origin);
		remover->RemoveWithFilter(base::Time(), base::Time::Max(), remove_mask,
								  chrome_browsing_data_remover::ALL_ORIGIN_TYPES,
								  std::move(origin_filter));
	}
	return true;
}

bool ClearSiteCookiesInternal(Profile *profile, const GURL &origin_url) {
	auto *remover = profile->GetBrowsingDataRemover();
	if (!remover)
		return false;
	if (origin_url.has_host()) {
		std::string registrable_domain = net::registry_controlled_domains::GetDomainAndRegistry(
			origin_url, net::registry_controlled_domains::INCLUDE_PRIVATE_REGISTRIES);
		if (registrable_domain.empty()) {
			registrable_domain = origin_url.HostNoBrackets();
		}
		if (!registrable_domain.empty()) {
			auto cookie_filter = content::BrowsingDataFilterBuilder::Create(
				content::BrowsingDataFilterBuilder::Mode::kDelete);
			cookie_filter->AddRegisterableDomain(registrable_domain);
			const uint64_t cookie_mask =
				content::BrowsingDataRemover::DATA_TYPE_COOKIES |
				content::BrowsingDataRemover::DATA_TYPE_DEVICE_BOUND_SESSIONS;
			remover->RemoveWithFilter(base::Time(), base::Time::Max(), cookie_mask,
									  chrome_browsing_data_remover::ALL_ORIGIN_TYPES,
									  std::move(cookie_filter));
		}
	}
	return true;
}

std::optional<ri_permission_type> MapPermissionRequestType(permissions::RequestType type) {
	switch (type) {
	case permissions::RequestType::kGeolocation:
		return RI_PERMISSION_GEOLOCATION;
	case permissions::RequestType::kNotifications:
		return RI_PERMISSION_NOTIFICATIONS;
	case permissions::RequestType::kMicStream:
		return RI_PERMISSION_AUDIO_CAPTURE;
	case permissions::RequestType::kCameraStream:
		return RI_PERMISSION_VIDEO_CAPTURE;
	default:
		return std::nullopt;
	}
}

PromptOptions BuildPromptOptions(permissions::PermissionPrompt::Delegate *delegate) {
	if (delegate && !delegate->Requests().empty() && delegate->Requests()[0] &&
		delegate->Requests()[0]->GetContentSettingsType() ==
			ContentSettingsType::GEOLOCATION_WITH_OPTIONS) {
		return GeolocationPromptOptions{GeolocationAccuracy::kPrecise};
	}
	return std::monostate();
}

} // namespace

class SdkPermissionPrompt final : public permissions::PermissionPrompt {
public:
	SdkPermissionPrompt(uint64_t request_id, permissions::PermissionPrompt::Delegate *delegate,
						bool auto_dismiss)
		: request_id_(request_id) {
		if (auto_dismiss && delegate) {
			base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
				FROM_HERE, base::BindOnce(
							   [](base::WeakPtr<SdkPermissionPrompt> prompt,
								  base::WeakPtr<permissions::PermissionPrompt::Delegate> weak) {
								   if (prompt && weak && weak->GetCurrentPrompt() == prompt.get())
									   weak->Dismiss(std::monostate());
							   },
							   weak_.GetWeakPtr(), delegate->GetWeakPtr()));
		}
	}

	~SdkPermissionPrompt() override {
		weak_.InvalidateWeakPtrs();
		if (request_id_ != 0) {
			Engine::Get().pending_permissions.erase(request_id_);
			request_id_ = 0;
		}
	}

	base::WeakPtr<SdkPermissionPrompt> GetWeakPtr() { return weak_.GetWeakPtr(); }
	void SetRequestId(uint64_t request_id) { request_id_ = request_id; }
	void ClearRequestId() { request_id_ = 0; }

	bool UpdateAnchor() override { return true; }

	TabSwitchingBehavior GetTabSwitchingBehavior() override {
		return TabSwitchingBehavior::kKeepPromptAlive;
	}

	permissions::PermissionPromptDisposition GetPromptDisposition() const override {
		return permissions::PermissionPromptDisposition::ANCHORED_BUBBLE;
	}

	bool IsAskPrompt() const override { return true; }

	std::optional<gfx::Rect> GetViewBoundsInScreen() const override { return std::nullopt; }

	std::vector<permissions::ElementAnchoredBubbleVariant> GetPromptVariants() const override {
		return {};
	}

	std::optional<permissions::feature_params::PermissionElementPromptPosition>
	GetPromptPosition() const override {
		return std::nullopt;
	}

private:
	uint64_t request_id_ = 0;
	base::WeakPtrFactory<SdkPermissionPrompt> weak_{this};
};

namespace {

std::unique_ptr<permissions::PermissionPrompt>
CreateSdkPermissionPrompt(ri_handle profile_id, ri_handle tab_id, content::WebContents *,
						  permissions::PermissionPrompt::Delegate *delegate) {
	if (!delegate || delegate->Requests().empty())
		return nullptr;

	// Require every request in the group to map to an exposed SDK permission
	// type so accepting a prompt never silently grants an unshown permission.
	std::deque<ri_permission_type> mapped_types;
	bool all_supported = true;
	for (const auto &req : delegate->Requests()) {
		if (!req) {
			all_supported = false;
			break;
		}
		auto mapped = MapPermissionRequestType(req->request_type());
		if (!mapped) {
			all_supported = false;
			break;
		}
		if (std::find(mapped_types.begin(), mapped_types.end(), *mapped) == mapped_types.end()) {
			mapped_types.push_back(*mapped);
		}
	}

	auto &engine = Engine::Get();
	if (!all_supported || mapped_types.empty() || !engine.callback || !engine.FindTab(tab_id)) {
		return std::make_unique<SdkPermissionPrompt>(/*request_id=*/0, delegate,
													 /*auto_dismiss=*/true);
	}

	const uint64_t request_id = engine.Next();
	const ri_permission_type first_type = mapped_types.front();
	const std::string origin_spec = delegate->GetRequestingOrigin().spec();
	auto prompt =
		std::make_unique<SdkPermissionPrompt>(request_id, delegate, /*auto_dismiss=*/false);

	PendingPermissionRequest pending;
	pending.kind = PendingPermissionRequest::Kind::kPromptDelegate;
	pending.profile = profile_id;
	pending.tab = tab_id;
	pending.remaining_types = std::move(mapped_types);
	pending.prompt_delegate = delegate->GetWeakPtr();
	pending.prompt = prompt->GetWeakPtr();
	pending.prompt_allow_once = false;
	pending.origin_spec = origin_spec;
	engine.pending_permissions.emplace(request_id, std::move(pending));

	delegate->SetPromptShown();
	PendingEvent event{RI_PERMISSION_REQUESTED,		 profile_id, tab_id,	 0, request_id,
					   static_cast<int>(first_type), {},		 origin_spec};
	engine.Emit(std::move(event));
	return prompt;
}

} // namespace

void InstallSdkPermissionPromptFactory(content::WebContents *contents, ri_handle profile,
									   ri_handle tab) {
	if (!contents)
		return;
	if (auto *manager = permissions::PermissionRequestManager::FromWebContents(contents)) {
		manager->set_view_factory_for_testing(
			base::BindRepeating(&CreateSdkPermissionPrompt, profile, tab));
	}
}

void Tab::RequestMediaAccessPermission(content::WebContents *web_contents,
									   const content::MediaStreamRequest &request,
									   content::MediaResponseCallback callback) {
	if (web_contents != contents_.get()) {
		std::move(callback).Run(blink::mojom::StreamDevicesSet(),
								blink::mojom::MediaStreamRequestResult::INVALID_STATE, nullptr);
		return;
	}
	const bool wants_audio =
		request.audio_type == blink::mojom::MediaStreamType::DEVICE_AUDIO_CAPTURE;
	const bool wants_video =
		request.video_type == blink::mojom::MediaStreamType::DEVICE_VIDEO_CAPTURE;
	if (!wants_audio && !wants_video) {
		MediaCaptureDevicesDispatcher::GetInstance()->ProcessMediaAccessRequest(
			contents_.get(), request, std::move(callback), nullptr);
		return;
	}
	HostContentSettingsMap *settings_map = nullptr;
	if (auto *profile_ptr = Profile::FromBrowserContext(contents_->GetBrowserContext()))
		settings_map = HostContentSettingsMapFactory::GetForProfile(profile_ptr);
	bool audio_allowed = false;
	bool video_allowed = false;
	if (settings_map && request.security_origin.is_valid()) {
		if (wants_audio) {
			const ri_site_permission_setting audio_setting = ReadPermissionSetting(
				settings_map, request.security_origin, ContentSettingsType::MEDIASTREAM_MIC);
			if (audio_setting == RI_SITE_PERMISSION_BLOCK) {
				std::move(callback).Run(blink::mojom::StreamDevicesSet(),
										blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED,
										nullptr);
				return;
			}
			audio_allowed = (audio_setting == RI_SITE_PERMISSION_ALLOW);
		}
		if (wants_video) {
			const ri_site_permission_setting video_setting = ReadPermissionSetting(
				settings_map, request.security_origin, ContentSettingsType::MEDIASTREAM_CAMERA);
			if (video_setting == RI_SITE_PERMISSION_BLOCK) {
				std::move(callback).Run(blink::mojom::StreamDevicesSet(),
										blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED,
										nullptr);
				return;
			}
			video_allowed = (video_setting == RI_SITE_PERMISSION_ALLOW);
		}
	}
	if ((!wants_audio || audio_allowed) && (!wants_video || video_allowed)) {
		MediaCaptureDevicesDispatcher::GetInstance()->ProcessMediaAccessRequest(
			contents_.get(), request, std::move(callback), nullptr);
		return;
	}
	auto &engine = Engine::Get();
	if (!engine.callback) {
		std::move(callback).Run(blink::mojom::StreamDevicesSet(),
								blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
		return;
	}
	const std::string origin_spec = request.security_origin.spec();
	PendingPermissionRequest pending;
	pending.kind = PendingPermissionRequest::Kind::kMediaStream;
	pending.profile = profile_;
	pending.tab = id_;
	pending.request = request;
	pending.callback = std::move(callback);
	pending.origin_spec = origin_spec;
	if (wants_audio && !audio_allowed)
		pending.remaining_types.push_back(RI_PERMISSION_AUDIO_CAPTURE);
	if (wants_video && !video_allowed)
		pending.remaining_types.push_back(RI_PERMISSION_VIDEO_CAPTURE);
	const uint64_t request_id = engine.Next();
	const ri_permission_type reported_type = pending.remaining_types.front();
	engine.pending_permissions.emplace(request_id, std::move(pending));
	PendingEvent event{RI_PERMISSION_REQUESTED,			profile_, id_,		  0, request_id,
					   static_cast<int>(reported_type), {},		  origin_spec};
	engine.Emit(std::move(event));
}

bool Tab::CheckMediaAccessPermission(content::RenderFrameHost *render_frame_host,
									 const url::Origin &security_origin,
									 blink::mojom::MediaStreamType type) {
	return MediaCaptureDevicesDispatcher::GetInstance()->CheckMediaAccessPermission(
		render_frame_host, security_origin, type);
}

void Engine::CancelAllPendingPermissions() {
	struct PromptToDismiss {
		base::WeakPtr<SdkPermissionPrompt> prompt;
		base::WeakPtr<permissions::PermissionPrompt::Delegate> delegate;
	};
	std::vector<content::MediaResponseCallback> to_deny_media;
	std::vector<PromptToDismiss> to_dismiss_prompts;
	for (auto &[_, pending] : pending_permissions) {
		if (pending.kind == PendingPermissionRequest::Kind::kMediaStream) {
			if (pending.callback)
				to_deny_media.push_back(std::move(pending.callback));
		} else {
			if (pending.prompt)
				pending.prompt->ClearRequestId();
			if (pending.prompt && pending.prompt_delegate)
				to_dismiss_prompts.push_back({pending.prompt, pending.prompt_delegate});
		}
	}
	pending_permissions.clear();
	for (auto &cb : to_deny_media) {
		std::move(cb).Run(blink::mojom::StreamDevicesSet(),
						  blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
	}
	for (const auto &entry : to_dismiss_prompts) {
		if (entry.prompt && entry.delegate &&
			entry.delegate->GetCurrentPrompt() == entry.prompt.get()) {
			entry.delegate->Dismiss(std::monostate());
		}
	}
}

void Tab::CancelPendingPermissions(std::optional<content::GlobalRenderFrameHostId> rfh_id) {
	struct PromptToDismiss {
		base::WeakPtr<SdkPermissionPrompt> prompt;
		base::WeakPtr<permissions::PermissionPrompt::Delegate> delegate;
	};
	auto &pending = Engine::Get().pending_permissions;
	std::vector<content::MediaResponseCallback> to_deny_media;
	std::vector<PromptToDismiss> to_dismiss_prompts;
	for (auto it = pending.begin(); it != pending.end();) {
		if (it->second.tab != id_) {
			++it;
			continue;
		}
		if (it->second.kind == PendingPermissionRequest::Kind::kMediaStream) {
			const bool matches_rfh =
				!rfh_id ||
				(it->second.request.has_value() &&
				 content::GlobalRenderFrameHostId(it->second.request->render_process_id,
												  it->second.request->render_frame_id) == *rfh_id);
			if (matches_rfh) {
				if (it->second.callback)
					to_deny_media.push_back(std::move(it->second.callback));
				it = pending.erase(it);
				continue;
			}
		} else if (!rfh_id) {
			if (it->second.prompt)
				it->second.prompt->ClearRequestId();
			if (it->second.prompt && it->second.prompt_delegate)
				to_dismiss_prompts.push_back({it->second.prompt, it->second.prompt_delegate});
			it = pending.erase(it);
			continue;
		}
		++it;
	}
	for (auto &cb : to_deny_media) {
		std::move(cb).Run(blink::mojom::StreamDevicesSet(),
						  blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
	}
	for (const auto &entry : to_dismiss_prompts) {
		if (entry.prompt && entry.delegate &&
			entry.delegate->GetCurrentPrompt() == entry.prompt.get()) {
			entry.delegate->Dismiss(std::monostate());
		}
	}
}

ri_status TabRespondPermission(uint64_t request_id, ri_permission_decision decision) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (decision != RI_PERMISSION_DENY && decision != RI_PERMISSION_ALLOW_ONCE &&
		decision != RI_PERMISSION_ALLOW_PERSISTENT && decision != RI_PERMISSION_DISMISS)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.pending_permissions.find(request_id);
	if (it == e.pending_permissions.end())
		return RI_INVALID_HANDLE;
	PendingPermissionRequest pending = std::move(it->second);
	e.pending_permissions.erase(it);
	auto *tab = e.FindTab(pending.tab);
	if (pending.kind == PendingPermissionRequest::Kind::kPromptDelegate) {
		base::WeakPtr<permissions::PermissionPrompt::Delegate> delegate = pending.prompt_delegate;
		base::WeakPtr<SdkPermissionPrompt> prompt = pending.prompt;
		if (!tab || !delegate || !prompt || delegate->GetCurrentPrompt() != prompt.get() ||
			pending.remaining_types.empty()) {
			if (prompt)
				prompt->ClearRequestId();
			return RI_INVALID_HANDLE;
		}
		if (decision == RI_PERMISSION_DISMISS) {
			prompt->ClearRequestId();
			delegate->SetDecisionTime();
			delegate->Dismiss(std::monostate());
			return RI_OK;
		}
		if (decision == RI_PERMISSION_DENY) {
			prompt->ClearRequestId();
			const PromptOptions prompt_options = BuildPromptOptions(delegate.get());
			delegate->SetDecisionTime();
			delegate->Deny(prompt_options);
			return RI_OK;
		}
		pending.remaining_types.pop_front();
		if (decision == RI_PERMISSION_ALLOW_ONCE)
			pending.prompt_allow_once = true;
		if (!pending.remaining_types.empty()) {
			const uint64_t next_request_id = e.Next();
			const ri_permission_type next_type = pending.remaining_types.front();
			const ri_handle profile_id = pending.profile;
			const ri_handle tab_id = pending.tab;
			const std::string origin_spec = pending.origin_spec;
			prompt->SetRequestId(next_request_id);
			e.pending_permissions.emplace(next_request_id, std::move(pending));
			PendingEvent event{
				RI_PERMISSION_REQUESTED,	 profile_id, tab_id,	 0, next_request_id,
				static_cast<int>(next_type), {},		 origin_spec};
			e.Emit(std::move(event));
			return RI_OK;
		}
		prompt->ClearRequestId();
		const PromptOptions prompt_options = BuildPromptOptions(delegate.get());
		delegate->SetDecisionTime();
		if (pending.prompt_allow_once)
			delegate->AcceptThisTime(prompt_options);
		else
			delegate->Accept(prompt_options);
		return RI_OK;
	}
	if (!tab) {
		std::move(pending.callback)
			.Run(blink::mojom::StreamDevicesSet(),
				 blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
		return RI_INVALID_HANDLE;
	}
	const ri_permission_type current_type = pending.remaining_types.front();
	if (decision == RI_PERMISSION_DISMISS) {
		std::move(pending.callback)
			.Run(blink::mojom::StreamDevicesSet(),
				 blink::mojom::MediaStreamRequestResult::PERMISSION_DISMISSED, nullptr);
		return RI_OK;
	}
	if (decision == RI_PERMISSION_DENY) {
		if (auto *profile_ptr = Profile::FromBrowserContext(tab->contents()->GetBrowserContext())) {
			if (auto *settings_map = HostContentSettingsMapFactory::GetForProfile(profile_ptr)) {
				if (pending.request && pending.request->security_origin.is_valid()) {
					if (auto cs_type = PermissionContentSettingType(current_type)) {
						WritePermissionSetting(settings_map, pending.request->security_origin,
											   *cs_type, CONTENT_SETTING_BLOCK,
											   /*is_one_time=*/false);
					}
				}
			}
		}
		std::move(pending.callback)
			.Run(blink::mojom::StreamDevicesSet(),
				 blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
		return RI_OK;
	}
	pending.remaining_types.pop_front();
	if (decision == RI_PERMISSION_ALLOW_PERSISTENT)
		pending.persist_types.push_back(current_type);
	else
		pending.allow_once_types.push_back(current_type);
	if (!pending.remaining_types.empty()) {
		const uint64_t next_request_id = e.Next();
		const ri_permission_type next_type = pending.remaining_types.front();
		const ri_handle profile_id = pending.profile;
		const ri_handle tab_id = pending.tab;
		const std::string origin_spec = pending.origin_spec;
		e.pending_permissions.emplace(next_request_id, std::move(pending));
		PendingEvent event{RI_PERMISSION_REQUESTED,		profile_id, tab_id,		0, next_request_id,
						   static_cast<int>(next_type), {},			origin_spec};
		e.Emit(std::move(event));
		return RI_OK;
	}
	if (!pending.request) {
		std::move(pending.callback)
			.Run(blink::mojom::StreamDevicesSet(),
				 blink::mojom::MediaStreamRequestResult::INVALID_STATE, nullptr);
		return RI_FAILED;
	}
	GrantMediaAccess(tab->contents(), *pending.request, std::move(pending.callback),
					 pending.persist_types, pending.allow_once_types);
	return RI_OK;
}

ri_status ProfileGetSitePermission(ri_handle profile_id, const char *origin,
								   ri_permission_type type,
								   ri_site_permission_setting *out_setting) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!out_setting)
		return RI_INVALID_ARGUMENT;
	auto cs_type = PermissionContentSettingType(type);
	auto origin_url = NormalizeOriginURL(origin);
	if (!cs_type || !origin_url)
		return RI_INVALID_ARGUMENT;
	ri_status lease_status = RI_OK;
	auto *lease = FindReadyProfileLease(profile_id, &lease_status);
	if (!lease)
		return lease_status;
	auto *settings_map = HostContentSettingsMapFactory::GetForProfile(lease->profile);
	if (!settings_map)
		return RI_NOT_READY;
	*out_setting = ReadPermissionSetting(settings_map, *origin_url, *cs_type);
	return RI_OK;
}

ri_status ProfileSetSitePermission(ri_handle profile_id, const char *origin,
								   ri_permission_type type, ri_site_permission_setting setting) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto cs_type = PermissionContentSettingType(type);
	auto origin_url = NormalizeOriginURL(origin);
	if (!cs_type || !origin_url)
		return RI_INVALID_ARGUMENT;
	std::optional<ContentSetting> mapped;
	switch (setting) {
	case RI_SITE_PERMISSION_ASK:
		mapped = std::nullopt;
		break;
	case RI_SITE_PERMISSION_ALLOW:
		mapped = CONTENT_SETTING_ALLOW;
		break;
	case RI_SITE_PERMISSION_BLOCK:
		mapped = CONTENT_SETTING_BLOCK;
		break;
	default:
		return RI_INVALID_ARGUMENT;
	}
	ri_status lease_status = RI_OK;
	auto *lease = FindReadyProfileLease(profile_id, &lease_status);
	if (!lease)
		return lease_status;
	auto *settings_map = HostContentSettingsMapFactory::GetForProfile(lease->profile);
	if (!settings_map)
		return RI_NOT_READY;
	WritePermissionSetting(settings_map, *origin_url, *cs_type, mapped, /*is_one_time=*/false);
	return RI_OK;
}

ri_status ProfileClearSiteData(ri_handle profile_id, const char *origin) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto origin_url = NormalizeOriginURL(origin);
	if (!origin_url)
		return RI_INVALID_ARGUMENT;
	ri_status lease_status = RI_OK;
	auto *lease = FindReadyProfileLease(profile_id, &lease_status);
	if (!lease)
		return lease_status;

	Profile *profile = lease->profile;
	if (auto *settings_map = HostContentSettingsMapFactory::GetForProfile(profile)) {
		ResetAllManagedPermissions(settings_map, *origin_url);
	}

	const uint64_t origin_mask = content::BrowsingDataRemover::DATA_TYPE_DOM_STORAGE |
								 content::BrowsingDataRemover::DATA_TYPE_CACHE |
								 content::BrowsingDataRemover::DATA_TYPE_PREFETCH_CACHE |
								 content::BrowsingDataRemover::DATA_TYPE_PRERENDER_CACHE |
								 content::BrowsingDataRemover::DATA_TYPE_MEDIA_LICENSES |
								 chrome_browsing_data_remover::DATA_TYPE_SITE_USAGE_DATA |
								 chrome_browsing_data_remover::DATA_TYPE_PERSISTENT_PERMISSION;
	ClearOriginBrowsingData(profile, *origin_url, origin_mask);
	ClearSiteCookiesInternal(profile, *origin_url);

	if (auto *history_service =
			HistoryServiceFactory::GetForProfile(profile, ServiceAccessType::EXPLICIT_ACCESS)) {
		if (lease->history_task_tracker) {
			history::QueryOptions options;
			options.max_count = 0;
			options.duplicate_policy = history::QueryOptions::REMOVE_ALL_DUPLICATES;
			options.policy_for_404_visits = history::VisitQuery404sPolicy::kInclude404s;
			options.host_only = true;
			const std::u16string query_text = base::UTF8ToUTF16(origin_url->host());
			const url::Origin target_origin = url::Origin::Create(*origin_url);
			history_service->QueryHistory(
				query_text, options,
				base::BindOnce(
					[](ri_handle target_profile_id, url::Origin expected_origin,
					   history::QueryResults results) {
						auto &profiles = Engine::Get().profiles;
						auto it = profiles.find(target_profile_id);
						if (it == profiles.end() || !it->second.profile)
							return;
						auto *svc = HistoryServiceFactory::GetForProfile(
							it->second.profile, ServiceAccessType::EXPLICIT_ACCESS);
						if (!svc)
							return;
						std::vector<GURL> urls_to_delete;
						for (const auto &row : results) {
							const GURL &candidate = row.url();
							if (candidate.is_valid() &&
								url::Origin::Create(candidate) == expected_origin) {
								urls_to_delete.push_back(candidate);
							}
						}
						if (!urls_to_delete.empty())
							svc->DeleteURLs(urls_to_delete);
					},
					profile_id, target_origin),
				lease->history_task_tracker.get());
		}
	}

	return RI_OK;
}

ri_status ProfileClearSiteCache(ri_handle profile_id, const char *origin) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto origin_url = NormalizeOriginURL(origin);
	if (!origin_url)
		return RI_INVALID_ARGUMENT;
	ri_status lease_status = RI_OK;
	auto *lease = FindReadyProfileLease(profile_id, &lease_status);
	if (!lease)
		return lease_status;
	const uint64_t cache_mask = content::BrowsingDataRemover::DATA_TYPE_CACHE |
								content::BrowsingDataRemover::DATA_TYPE_PREFETCH_CACHE |
								content::BrowsingDataRemover::DATA_TYPE_PRERENDER_CACHE;
	return ClearOriginBrowsingData(lease->profile, *origin_url, cache_mask) ? RI_OK : RI_NOT_READY;
}

ri_status ProfileClearSiteCookies(ri_handle profile_id, const char *origin) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto origin_url = NormalizeOriginURL(origin);
	if (!origin_url)
		return RI_INVALID_ARGUMENT;
	ri_status lease_status = RI_OK;
	auto *lease = FindReadyProfileLease(profile_id, &lease_status);
	if (!lease)
		return lease_status;
	return ClearSiteCookiesInternal(lease->profile, *origin_url) ? RI_OK : RI_NOT_READY;
}

ri_status ProfileDeleteHistoryURL(ri_handle profile_id, const char *url) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!url)
		return RI_INVALID_ARGUMENT;
	const GURL parsed(url);
	if (!parsed.is_valid())
		return RI_INVALID_ARGUMENT;
	ri_status lease_status = RI_OK;
	auto *lease = FindReadyProfileLease(profile_id, &lease_status);
	if (!lease)
		return lease_status;
	auto *history_service =
		HistoryServiceFactory::GetForProfile(lease->profile, ServiceAccessType::EXPLICIT_ACCESS);
	if (!history_service)
		return RI_NOT_READY;
	history_service->DeleteURLs({parsed});
	return RI_OK;
}

ri_status ProfileClearHistory(ri_handle profile_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	ri_status lease_status = RI_OK;
	auto *lease = FindReadyProfileLease(profile_id, &lease_status);
	if (!lease)
		return lease_status;
	if (auto *remover = lease->profile->GetBrowsingDataRemover()) {
		remover->Remove(base::Time(), base::Time::Max(),
						chrome_browsing_data_remover::DATA_TYPE_HISTORY,
						chrome_browsing_data_remover::ALL_ORIGIN_TYPES);
		return RI_OK;
	}
	return RI_NOT_READY;
}

HistorySession::HistorySession(ri_handle id, ri_handle profile, Profile *native_profile,
							   ri_history_callback callback, void *context)
	: id_(id), profile_(profile), callback_(callback), context_(context),
	  service_(HistoryServiceFactory::GetForProfile(native_profile,
													ServiceAccessType::EXPLICIT_ACCESS)) {}

HistorySession::~HistorySession() {
	++epoch_;
	weak_.InvalidateWeakPtrs();
	tracker_.TryCancelAll();
}

void HistorySession::Query(uint64_t request, const std::string &query_utf8, int64_t end_time_us,
						   uint32_t max_count) {
	constexpr uint32_t kDefaultPageSize = 100;
	constexpr uint32_t kMaxPageSize = 1000;
	const uint64_t request_epoch = epoch_;
	if (!service_) {
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE,
			base::BindOnce(&HistorySession::Deliver, weak_.GetWeakPtr(), request_epoch, request,
						   std::vector<OwnedEntry>(), /*next_end_time_us=*/0, /*has_more=*/false));
		return;
	}

	const uint32_t effective_max_count =
		max_count == 0 ? kDefaultPageSize : std::min<uint32_t>(max_count, kMaxPageSize);

	history::QueryOptions options;
	options.max_count = static_cast<int>(effective_max_count);
	options.duplicate_policy = history::QueryOptions::REMOVE_DUPLICATES_PER_DAY;
	options.policy_for_404_visits = history::VisitQuery404sPolicy::kExclude404s;
	options.visit_order = history::QueryOptions::RECENT_FIRST;
	if (end_time_us > 0) {
		options.end_time = base::Time::UnixEpoch() + base::Microseconds(end_time_us);
	}

	const std::u16string text_query = base::UTF8ToUTF16(query_utf8);
	service_->QueryHistory(text_query, options,
						   base::BindOnce(&HistorySession::OnHistoryResults, weak_.GetWeakPtr(),
										  request_epoch, request, end_time_us),
						   &tracker_);
}

void HistorySession::Cancel() {
	++epoch_;
	tracker_.TryCancelAll();
}

void HistorySession::OnHistoryResults(uint64_t request_epoch, uint64_t request,
									  int64_t requested_end_time_us,
									  history::QueryResults results) {
	if (request_epoch != epoch_)
		return;
	std::vector<OwnedEntry> entries;
	entries.reserve(results.size());
	int64_t oldest_visit_time_us = 0;
	bool has_oldest = false;
	for (const auto &row : results) {
		if (!row.url().is_valid())
			continue;
		const int64_t visit_time_us = (row.visit_time() - base::Time::UnixEpoch()).InMicroseconds();
		if (!has_oldest || visit_time_us < oldest_visit_time_us) {
			oldest_visit_time_us = visit_time_us;
			has_oldest = true;
		}
		entries.push_back(OwnedEntry{
			row.url().spec(),
			base::UTF16ToUTF8(row.title()),
			visit_time_us,
			std::max<int32_t>(1, row.visit_count()),
		});
	}
	const bool can_advance =
		has_oldest && oldest_visit_time_us > 0 &&
		(requested_end_time_us == 0 || oldest_visit_time_us < requested_end_time_us);
	const bool has_more = !entries.empty() && !results.reached_beginning() && can_advance;
	const int64_t next_end_time_us = has_more ? oldest_visit_time_us : 0;
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE, base::BindOnce(&HistorySession::Deliver, weak_.GetWeakPtr(), request_epoch,
								  request, std::move(entries), next_end_time_us, has_more));
}

void HistorySession::Deliver(uint64_t request_epoch, uint64_t request,
							 std::vector<OwnedEntry> entries, int64_t next_end_time_us,
							 bool has_more) {
	if (request_epoch != epoch_)
		return;
	std::vector<ri_history_entry> marshaled;
	marshaled.reserve(entries.size());
	for (const auto &entry : entries) {
		marshaled.push_back(ri_history_entry{
			entry.url.c_str(),
			entry.title.c_str(),
			entry.visit_time_us,
			entry.visit_count,
		});
	}
	ri_history_page page{};
	page.struct_size = sizeof(page);
	page.session = id_;
	page.request_id = request;
	page.entries = marshaled.empty() ? nullptr : marshaled.data();
	page.count = marshaled.size();
	page.next_end_time_us = next_end_time_us;
	page.has_more = has_more ? 1 : 0;
	// Copy these before calling out: the callback may close this session.
	auto completion = callback_;
	void *completion_context = context_;
	completion(completion_context, &page);
}

ri_status HistoryOpen(ri_handle profile, ri_history_callback callback, void *context,
					  ri_handle *out) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!callback || !out)
		return RI_INVALID_ARGUMENT;
	ri_status lease_status = RI_OK;
	auto *lease = FindReadyProfileLease(profile, &lease_status);
	if (!lease)
		return lease_status;
	auto &e = Engine::Get();
	const auto id = e.Next();
	e.histories.emplace(
		id, std::make_unique<HistorySession>(id, profile, lease->profile, callback, context));
	*out = id;
	return RI_OK;
}

ri_status HistoryClose(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	return Engine::Get().histories.erase(id) ? RI_OK : RI_INVALID_HANDLE;
}

ri_status HistoryQuery(ri_handle id, uint64_t request, const char *query, int64_t end_time_us,
					   uint32_t max_count) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (end_time_us < 0)
		return RI_INVALID_ARGUMENT;
	if (query && !base::IsStringUTF8(query))
		return RI_INVALID_ARGUMENT;
	auto &sessions = Engine::Get().histories;
	auto it = sessions.find(id);
	if (it == sessions.end())
		return RI_INVALID_HANDLE;
	it->second->Query(request, query ? std::string(query) : std::string(), end_time_us, max_count);
	return RI_OK;
}

ri_status HistoryCancel(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &sessions = Engine::Get().histories;
	auto it = sessions.find(id);
	if (it == sessions.end())
		return RI_INVALID_HANDLE;
	it->second->Cancel();
	return RI_OK;
}

} // namespace riarc::sdk
