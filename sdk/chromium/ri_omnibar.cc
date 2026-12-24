#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/containers/span.h"
#include "base/functional/bind.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/autocomplete/chrome_autocomplete_provider_client.h"
#include "chrome/browser/extensions/api/omnibox/omnibox_api.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "components/omnibox/browser/autocomplete_input.h"
#include "components/omnibox/browser/autocomplete_provider.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "content/public/browser/navigation_controller.h"
#include "content/public/browser/web_contents.h"
#include "extensions/browser/extension_registry.h"
#include "extensions/buildflags/buildflags.h"
#include "services/network/public/cpp/resource_request_body.h"
#include "ui/base/window_open_disposition.h"
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

ri_omnibar_match_category ClassifyOmnibarMatchCategory(const AutocompleteMatch &match) {
	if (AutocompleteMatch::IsSearchType(match.type))
		return RI_OMNIBAR_CATEGORY_SEARCH;
	switch (match.type) {
	case omnibox::AutocompleteMatchType::kBookmarkTitle:
		return RI_OMNIBAR_CATEGORY_BOOKMARK;
	case omnibox::AutocompleteMatchType::kHistoryUrl:
	case omnibox::AutocompleteMatchType::kHistoryTitle:
	case omnibox::AutocompleteMatchType::kHistoryBody:
	case omnibox::AutocompleteMatchType::kHistoryKeyword:
	case omnibox::AutocompleteMatchType::kHistoryCluster:
	case omnibox::AutocompleteMatchType::kHistoryEmbeddings:
	case omnibox::AutocompleteMatchType::kHistoryEmbeddingsAnswer:
		return RI_OMNIBAR_CATEGORY_HISTORY;
	case omnibox::AutocompleteMatchType::kUrlWhatYouTyped:
	case omnibox::AutocompleteMatchType::kNavsuggest:
	case omnibox::AutocompleteMatchType::kNavsuggestPersonalized:
	case omnibox::AutocompleteMatchType::kTileNavsuggest:
	case omnibox::AutocompleteMatchType::kClipboardUrl:
	case omnibox::AutocompleteMatchType::kOpenTab:
	case omnibox::AutocompleteMatchType::kTileMostVisitedSite:
		return RI_OMNIBAR_CATEGORY_URL;
	default:
		break;
	}
	if (match.provider) {
		switch (match.provider->type()) {
		case AutocompleteProvider::Type::kBookmark:
			return RI_OMNIBAR_CATEGORY_BOOKMARK;
		case AutocompleteProvider::Type::kHistoryUrl:
		case AutocompleteProvider::Type::kHistoryQuick:
		case AutocompleteProvider::Type::kHistoryFuzzy:
		case AutocompleteProvider::Type::kHistoryClusterProvider:
		case AutocompleteProvider::Type::kHistoryEmbeddings:
		case AutocompleteProvider::Type::kShortcuts:
			return RI_OMNIBAR_CATEGORY_HISTORY;
		case AutocompleteProvider::Type::kSearch:
		case AutocompleteProvider::Type::kOnDeviceHead:
		case AutocompleteProvider::Type::kVoiceSuggest:
			return RI_OMNIBAR_CATEGORY_SEARCH;
		default:
			break;
		}
	}
	return RI_OMNIBAR_CATEGORY_OTHER;
}

} // namespace

OmnibarSession::OmnibarSession(ri_handle id, ri_handle profile, Profile *native_profile,
							   ri_omnibar_callback callback, void *context)
	: id(id), profile(profile), callback(callback), context(context) {
	auto client = std::make_unique<ChromeAutocompleteProviderClient>(
		native_profile, base::BindRepeating(
							[](ri_handle session_id) -> content::WebContents * {
								auto &engine = Engine::Get();
								auto session = engine.omnibars.find(session_id);
								if (session == engine.omnibars.end())
									return nullptr;
								auto tab = engine.tabs.find(session->second->active_tab);
								return tab == engine.tabs.end() ? nullptr : tab->second->contents();
							},
							id));
	AutocompleteControllerConfig config;
	config.provider_types = static_cast<int>(AutocompleteProvider::Type::kHistoryUrl) |
							static_cast<int>(AutocompleteProvider::Type::kHistoryQuick) |
							static_cast<int>(AutocompleteProvider::Type::kSearch) |
							static_cast<int>(AutocompleteProvider::Type::kKeyword) |
							static_cast<int>(AutocompleteProvider::Type::kShortcuts) |
							static_cast<int>(AutocompleteProvider::Type::kBookmark);
	controller = std::make_unique<AutocompleteController>(std::move(client), config);
	controller->AddObserver(this);
}

OmnibarSession::~OmnibarSession() {
	controller->RemoveObserver(this);
}

void OmnibarSession::BeginQuery() {
	// Start() supersedes provider work while retaining Chromium's cached
	// matches. Invalidate our payloads without clearing that engine state.
	++epoch;
	snapshots.clear();
}

void OmnibarSession::Cancel() {
	++epoch;
	controller->Stop(AutocompleteStopReason::kClobbered);
	++epoch;
	snapshots.clear();
}

void OmnibarSession::OnResultChanged(AutocompleteController *, bool) {
	const auto generation = ++next_generation;
	auto matches = std::make_shared<std::vector<AutocompleteMatch>>();
	for (const auto &match : controller->result()) {
		// Chromium also emits instructional keyword placeholders without a
		// navigable destination. Only actionable candidates cross the ABI.
		if (match.destination_url.is_valid())
			matches->push_back(match);
	}
	const bool done = controller->done();
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE,
		base::BindOnce(
			[](base::WeakPtr<OmnibarSession> session, uint64_t epoch, uint64_t request,
			   uint64_t generation, bool done,
			   std::shared_ptr<std::vector<AutocompleteMatch>> matches) {
				if (!session || session->epoch != epoch || session->request != request ||
					generation != session->next_generation)
					return;
				session->snapshots.clear();
				session->snapshots[generation] = matches;
				std::vector<std::string> strings;
				strings.reserve(matches->size() * 5);
				std::vector<ri_omnibar_candidate> candidates;
				candidates.reserve(matches->size());
				for (size_t i = 0; i < matches->size(); ++i) {
					const auto &m = (*matches)[i];
					strings.push_back(m.destination_url.spec());
					strings.push_back(base::UTF16ToUTF8(m.contents));
					strings.push_back(base::UTF16ToUTF8(m.description));
					strings.push_back(base::UTF16ToUTF8(m.fill_into_edit));
					strings.push_back(base::UTF16ToUTF8(m.inline_autocompletion));
					const auto n = i * 5;
					candidates.push_back({i + 1, strings[n].c_str(), strings[n + 1].c_str(),
										  strings[n + 2].c_str(), strings[n + 3].c_str(),
										  i == 0 && m.allowed_to_be_default_match,
										  AutocompleteMatch::IsSearchType(m.type),
										  strings[n + 4].c_str(), ClassifyOmnibarMatchCategory(m)});
				}
				ri_omnibar_snapshot snapshot{session->id,
											 request,
											 generation,
											 candidates.data(),
											 candidates.size(),
											 done,
											 sizeof(ri_omnibar_snapshot),
											 sizeof(ri_omnibar_candidate)};
				// Copy these before calling out: the callback may close this session.
				auto callback = session->callback;
				void *context = session->context;
				callback(context, &snapshot);
			},
			weak.GetWeakPtr(), epoch, request, generation, done, matches));
}

ri_status OmnibarOpen(ri_handle profile, ri_omnibar_callback callback, void *context,
					  ri_handle *out) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!callback || !out)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.profiles.find(profile);
	if (it == e.profiles.end())
		return RI_INVALID_HANDLE;
	if (!it->second.profile)
		return RI_NOT_READY;
	const auto id = e.Next();
	e.omnibars.emplace(
		id, std::make_unique<OmnibarSession>(id, profile, it->second.profile, callback, context));
	*out = id;
	return RI_OK;
}

ri_status OmnibarClose(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	return Engine::Get().omnibars.erase(id) ? RI_OK : RI_INVALID_HANDLE;
}

ri_status OmnibarCancel(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &sessions = Engine::Get().omnibars;
	if (!sessions.contains(id))
		return RI_INVALID_HANDLE;
	sessions.at(id)->Cancel();
	return RI_OK;
}

ri_status OmnibarQuery(ri_handle id, uint64_t request, const char *text, size_t cursor,
					   ri_handle active) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!text || !base::IsStringUTF8(text))
		return RI_INVALID_ARGUMENT;
	std::string value(text);
	if (cursor > value.size() || !base::IsStringUTF8(value.substr(0, cursor)))
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto &sessions = e.omnibars;
	if (!sessions.contains(id))
		return RI_INVALID_HANDLE;
	auto &session = *sessions.at(id);
	auto *tab = active ? e.FindTab(active) : nullptr;
	if (active && (!tab || tab->profile() != session.profile))
		return RI_INVALID_HANDLE;
	session.BeginQuery();
	session.active_tab = active;
	session.request = request;
	session.text = base::UTF8ToUTF16(value);
	AutocompleteInput input(
		session.text, base::UTF8ToUTF16(value.substr(0, cursor)).size(),
		metrics::OmniboxEventProto::OTHER,
		session.controller->autocomplete_provider_client()->GetSchemeClassifier());
	if (tab)
		input.set_current_url(tab->contents()->GetLastCommittedURL());
	session.controller->Start(input);
	return RI_OK;
}

ri_status OmnibarAccept(ri_handle id, uint64_t generation, uint64_t candidate, ri_handle target,
						ri_handle *out) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!out)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	if (!e.omnibars.contains(id))
		return RI_INVALID_HANDLE;
	auto &session = *e.omnibars.at(id);
	auto it = session.snapshots.find(generation);
	if (it == session.snapshots.end() || candidate == 0 || candidate > it->second->size())
		return RI_CANCELLED;
	AutocompleteMatch match((*it->second)[candidate - 1]);
	if (match.takeover_action)
		return RI_UNSUPPORTED;
	auto *tab = target ? e.FindTab(target) : nullptr;
	if (target && (!tab || tab->profile() != session.profile))
		return RI_INVALID_HANDLE;
	if (match.search_terms_args)
		session.controller->SetMatchDestinationURL(&match);
#if BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	{
		auto prof_it = e.profiles.find(session.profile);
		Profile *native_profile =
			(prof_it != e.profiles.end()) ? prof_it->second.profile.get() : nullptr;
		TemplateURLService *turl_service =
			native_profile ? TemplateURLServiceFactory::GetForProfile(native_profile) : nullptr;
		const TemplateURL *template_url =
			turl_service ? match.GetTemplateURL(turl_service) : nullptr;
		if (template_url && template_url->type() == TemplateURL::OMNIBOX_API_EXTENSION) {
			const std::string ext_id = template_url->GetExtensionId();
			auto *registry = extensions::ExtensionRegistry::Get(native_profile);
			if (!registry || !registry->enabled_extensions().GetByID(ext_id))
				return RI_CANCELLED;
			if (!target) {
				auto status = CreateTab(session.profile, "about:blank", &target);
				if (status != RI_OK)
					return status;
				tab = e.FindTab(target);
			}
			if (!tab || !tab->contents())
				return RI_NOT_READY;
			std::u16string remaining_input;
			AutocompleteInput::SplitKeywordFromInput(match.fill_into_edit, true, &remaining_input);
			const std::string extension_input =
				(match.provider &&
				 match.provider->type() == AutocompleteProvider::Type::kUnscopedExtension)
					? base::UTF16ToUTF8(match.fill_into_edit)
					: base::UTF16ToUTF8(remaining_input);
			extensions::ExtensionOmniboxEventRouter::OnInputEntered(
				tab->contents(), ext_id, extension_input, WindowOpenDisposition::kCurrentTab);
			session.Cancel();
			*out = target;
			return RI_OK;
		}
	}
#endif // BUILDFLAG(ENABLE_EXTENSIONS_CORE)
	if (!match.destination_url.is_valid())
		return RI_NOT_READY;
	if (!target) {
		auto status = CreateTab(session.profile, "about:blank", &target);
		if (status != RI_OK)
			return status;
		tab = e.FindTab(target);
	}
	content::NavigationController::LoadURLParams params(match.destination_url);
	params.transition_type = match.transition;
	if (match.post_content) {
		params.load_type = content::NavigationController::LOAD_TYPE_HTTP_POST;
		params.post_data = network::ResourceRequestBody::CreateFromCopyOfBytes(
			base::as_byte_span(match.post_content->second));
		params.extra_headers = "Content-Type: " + match.post_content->first;
	}
	for (const auto &[name, value] : match.extra_headers) {
		if (!params.extra_headers.empty())
			params.extra_headers += "\r\n";
		params.extra_headers += name + ": " + value;
	}
	tab->NavigateMatch(params, session.text, match);
	session.Cancel();
	*out = target;
	return RI_OK;
}

} // namespace riarc::sdk
