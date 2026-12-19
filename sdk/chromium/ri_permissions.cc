#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/barrier_closure.h"
#include "base/functional/bind.h"
#include "base/functional/callback.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/time/time.h"
#include "chrome/browser/browsing_data/chrome_browsing_data_remover_constants.h"
#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/media/webrtc/desktop_capture_devices_util.h"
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
#include "content/public/browser/desktop_media_id.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_process_host.h"
#include "content/public/browser/web_contents.h"
#include "net/base/registry_controlled_domains/registry_controlled_domain.h"
#include "third_party/blink/public/mojom/mediastream/media_stream.mojom.h"
#include "url/gurl.h"
#include "url/origin.h"
#include <algorithm>
#include <array>
#include <memory>
#include <optional>
#include <set>
#include <string>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

constexpr std::array<ri_permission_type, 16> kManagedPermissionTypes = {
	RI_PERMISSION_GEOLOCATION,
	RI_PERMISSION_NOTIFICATIONS,
	RI_PERMISSION_AUDIO_CAPTURE,
	RI_PERMISSION_VIDEO_CAPTURE,
	RI_PERMISSION_CLIPBOARD_READ_WRITE,
	RI_PERMISSION_AUTOMATIC_DOWNLOADS,
	RI_PERMISSION_MIDI_SYSEX,
	RI_PERMISSION_WINDOW_MANAGEMENT,
	RI_PERMISSION_IDLE_DETECTION,
	RI_PERMISSION_LOCAL_FONTS,
	RI_PERMISSION_KEYBOARD_LOCK,
	RI_PERMISSION_POINTER_LOCK,
	RI_PERMISSION_LOCAL_NETWORK,
	RI_PERMISSION_LOOPBACK_NETWORK,
	RI_PERMISSION_SENSORS,
	RI_PERMISSION_STORAGE_ACCESS,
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
	case RI_PERMISSION_CLIPBOARD_READ_WRITE:
		return ContentSettingsType::CLIPBOARD_READ_WRITE;
	case RI_PERMISSION_DISPLAY_CAPTURE:
		return std::nullopt;
	case RI_PERMISSION_AUTOMATIC_DOWNLOADS:
		return ContentSettingsType::AUTOMATIC_DOWNLOADS;
	case RI_PERMISSION_MIDI_SYSEX:
		return ContentSettingsType::MIDI_SYSEX;
	case RI_PERMISSION_WINDOW_MANAGEMENT:
		return ContentSettingsType::WINDOW_MANAGEMENT;
	case RI_PERMISSION_IDLE_DETECTION:
		return ContentSettingsType::IDLE_DETECTION;
	case RI_PERMISSION_LOCAL_FONTS:
		return ContentSettingsType::LOCAL_FONTS;
	case RI_PERMISSION_KEYBOARD_LOCK:
		return ContentSettingsType::KEYBOARD_LOCK;
	case RI_PERMISSION_POINTER_LOCK:
		return ContentSettingsType::POINTER_LOCK;
	case RI_PERMISSION_LOCAL_NETWORK:
		return ContentSettingsType::LOCAL_NETWORK;
	case RI_PERMISSION_LOOPBACK_NETWORK:
		return ContentSettingsType::LOOPBACK_NETWORK;
	case RI_PERMISSION_SENSORS:
		return ContentSettingsType::SENSORS;
	case RI_PERMISSION_STORAGE_ACCESS:
		return ContentSettingsType::STORAGE_ACCESS;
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

bool IsDisplayCaptureRequest(const content::MediaStreamRequest &request) {
	return request.video_type == blink::mojom::MediaStreamType::DISPLAY_VIDEO_CAPTURE ||
		   request.video_type == blink::mojom::MediaStreamType::DISPLAY_VIDEO_CAPTURE_THIS_TAB ||
		   request.video_type == blink::mojom::MediaStreamType::DISPLAY_VIDEO_CAPTURE_SET ||
		   request.audio_type == blink::mojom::MediaStreamType::DISPLAY_AUDIO_CAPTURE;
}

void GrantMediaAccess(content::WebContents *contents, const content::MediaStreamRequest &request,
					  content::MediaResponseCallback callback,
					  const std::vector<ri_permission_type> &persist_types,
					  const std::vector<ri_permission_type> &allow_once_types) {
	if (IsDisplayCaptureRequest(request)) {
		if (request.video_type == blink::mojom::MediaStreamType::NO_SERVICE) {
			std::move(callback).Run(blink::mojom::StreamDevicesSet(),
									blink::mojom::MediaStreamRequestResult::INVALID_STATE, nullptr);
			return;
		}
		auto *main_rfh = contents->GetPrimaryMainFrame();
		if (!main_rfh) {
			std::move(callback).Run(blink::mojom::StreamDevicesSet(),
									blink::mojom::MediaStreamRequestResult::INVALID_STATE, nullptr);
			return;
		}
		// Headless display capture grants this tab's own WebContents surface
		// without presenting Chromium's Views desktop media picker window.
		content::DesktopMediaID media_id(
			content::DesktopMediaID::TYPE_WEB_CONTENTS, content::DesktopMediaID::kNullId,
			content::WebContentsMediaCaptureId(main_rfh->GetProcess()->GetDeprecatedID(),
											   main_rfh->GetRoutingID()));
		const bool capture_audio =
			request.audio_type == blink::mojom::MediaStreamType::DISPLAY_AUDIO_CAPTURE;
		media_id.audio_share = capture_audio;
		GetDevicesForDesktopCapture(
			contents, media_id, request.video_type, request.audio_type, request.security_origin,
			capture_audio, request.disable_local_echo, request.suppress_local_audio_playback,
			request.restrict_own_audio, /*display_notification=*/false, u"RiArc",
			/*captured_surface_control_active=*/false,
			base::BindOnce(
				[](content::MediaResponseCallback cb, blink::mojom::StreamDevices devices,
				   std::unique_ptr<content::MediaStreamUI> ui) {
					blink::mojom::StreamDevicesSet devices_set;
					devices_set.stream_devices.push_back(blink::mojom::StreamDevices::New(devices));
					std::move(cb).Run(devices_set, blink::mojom::MediaStreamRequestResult::OK,
									  std::move(ui));
				},
				std::move(callback)));
		return;
	}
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

bool ClearOriginBrowsingData(Profile *profile, const GURL &origin_url, uint64_t remove_mask,
							 content::BrowsingDataRemover::Observer *observer) {
	auto *remover = profile->GetBrowsingDataRemover();
	if (!remover)
		return false;
	const url::Origin parsed_origin = url::Origin::Create(origin_url);
	if (!parsed_origin.opaque()) {
		auto origin_filter = content::BrowsingDataFilterBuilder::Create(
			content::BrowsingDataFilterBuilder::Mode::kDelete,
			content::BrowsingDataFilterBuilder::OriginMatchingMode::kOriginAndThirdParty);
		origin_filter->AddOrigin(parsed_origin);
		if (observer) {
			remover->RemoveWithFilterAndReply(base::Time(), base::Time::Max(), remove_mask,
											  chrome_browsing_data_remover::ALL_ORIGIN_TYPES,
											  std::move(origin_filter), observer);
		} else {
			remover->RemoveWithFilter(base::Time(), base::Time::Max(), remove_mask,
									  chrome_browsing_data_remover::ALL_ORIGIN_TYPES,
									  std::move(origin_filter));
		}
		return true;
	}
	return false;
}

bool ClearSiteCookiesInternal(Profile *profile, const GURL &origin_url,
							  content::BrowsingDataRemover::Observer *observer) {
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
			if (observer) {
				remover->RemoveWithFilterAndReply(base::Time(), base::Time::Max(), cookie_mask,
												  chrome_browsing_data_remover::ALL_ORIGIN_TYPES,
												  std::move(cookie_filter), observer);
			} else {
				remover->RemoveWithFilter(base::Time(), base::Time::Max(), cookie_mask,
										  chrome_browsing_data_remover::ALL_ORIGIN_TYPES,
										  std::move(cookie_filter));
			}
			return true;
		}
	}
	return false;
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
	case permissions::RequestType::kClipboard:
		return RI_PERMISSION_CLIPBOARD_READ_WRITE;
	case permissions::RequestType::kMultipleDownloads:
		return RI_PERMISSION_AUTOMATIC_DOWNLOADS;
	case permissions::RequestType::kMidiSysex:
		return RI_PERMISSION_MIDI_SYSEX;
	case permissions::RequestType::kWindowManagement:
		return RI_PERMISSION_WINDOW_MANAGEMENT;
	case permissions::RequestType::kIdleDetection:
		return RI_PERMISSION_IDLE_DETECTION;
	case permissions::RequestType::kLocalFonts:
		return RI_PERMISSION_LOCAL_FONTS;
	case permissions::RequestType::kKeyboardLock:
		return RI_PERMISSION_KEYBOARD_LOCK;
	case permissions::RequestType::kPointerLock:
		return RI_PERMISSION_POINTER_LOCK;
	case permissions::RequestType::kLocalNetwork:
		return RI_PERMISSION_LOCAL_NETWORK;
	case permissions::RequestType::kLoopbackNetwork:
		return RI_PERMISSION_LOOPBACK_NETWORK;
	case permissions::RequestType::kSensors:
		return RI_PERMISSION_SENSORS;
	case permissions::RequestType::kStorageAccess:
	case permissions::RequestType::kTopLevelStorageAccess:
		return RI_PERMISSION_STORAGE_ACCESS;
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

class BrowsingDataClearTracker final {
public:
	BrowsingDataClearTracker() = default;
	~BrowsingDataClearTracker() = default;

	content::BrowsingDataRemover::Observer *Track(content::BrowsingDataRemover *remover,
												  base::OnceCallback<void(uint64_t)> on_done) {
		auto entry = std::make_unique<Entry>(this, remover, std::move(on_done));
		auto *raw = entry.get();
		entries_.push_back(std::move(entry));
		return raw;
	}

private:
	class Entry final : public content::BrowsingDataRemover::Observer {
	public:
		Entry(BrowsingDataClearTracker *owner, content::BrowsingDataRemover *remover,
			  base::OnceCallback<void(uint64_t)> on_done)
			: owner_(owner), remover_(remover), on_done_(std::move(on_done)) {
			if (remover_)
				remover_->AddObserver(this);
		}
		~Entry() override {
			if (remover_)
				remover_->RemoveObserver(this);
		}

		void OnBrowsingDataRemoverDone(uint64_t failed_data_types) override {
			if (remover_) {
				remover_->RemoveObserver(this);
				remover_ = nullptr;
			}
			auto callback = std::move(on_done_);
			auto *owner = owner_.get();
			owner_ = nullptr;
			if (owner)
				owner->Erase(this);
			if (callback)
				std::move(callback).Run(failed_data_types);
		}

	private:
		raw_ptr<BrowsingDataClearTracker> owner_ = nullptr;
		raw_ptr<content::BrowsingDataRemover> remover_ = nullptr;
		base::OnceCallback<void(uint64_t)> on_done_;
	};

	void Erase(Entry *target) {
		std::erase_if(entries_, [target](const auto &entry) { return entry.get() == target; });
	}

	std::vector<std::unique_ptr<Entry>> entries_;
};

void BrowsingDataClearTrackerDeleter::operator()(BrowsingDataClearTracker *ptr) const {
	delete ptr;
}

namespace {

BrowsingDataClearTracker *EnsureBrowsingDataTracker(ProfileLease *lease) {
	if (!lease->browsing_data_tracker) {
		lease->browsing_data_tracker.reset(new BrowsingDataClearTracker());
	}
	return lease->browsing_data_tracker.get();
}

void EmitSiteDataCleared(ri_handle profile_id, ri_site_data_scope scope, std::string origin,
						 bool succeeded) {
	PendingEvent event{RI_SITE_DATA_CLEARED, profile_id, 0, 0, 0, succeeded ? RI_OK : RI_FAILED, {},
					   std::move(origin)};
	event.boolean_flag = static_cast<int32_t>(scope);
	Engine::Get().Emit(std::move(event));
}

void EmitHistoryCleared(ri_handle profile_id, bool clear_all, std::string url, bool succeeded) {
	PendingEvent event{RI_HISTORY_CLEARED, profile_id, 0, 0, 0, succeeded ? RI_OK : RI_FAILED, {},
					   std::move(url)};
	event.boolean_flag = clear_all ? 1 : 0;
	Engine::Get().Emit(std::move(event));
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
			auto &engine = Engine::Get();
			auto it = engine.pending_permissions.find(request_id_);
			if (it != engine.pending_permissions.end()) {
				PendingEvent cancelled{RI_PERMISSION_CANCELLED,
									   it->second.profile,
									   it->second.tab,
									   0,
									   request_id_,
									   RI_CANCELLED,
									   {},
									   it->second.origin_spec};
				engine.pending_permissions.erase(it);
				engine.Emit(std::move(cancelled));
			}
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
	const bool wants_display = IsDisplayCaptureRequest(request);
	if (wants_display) {
		auto &engine = Engine::Get();
		if (!engine.callback) {
			std::move(callback).Run(blink::mojom::StreamDevicesSet(),
									blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED,
									nullptr);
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
		pending.remaining_types.push_back(RI_PERMISSION_DISPLAY_CAPTURE);
		const uint64_t request_id = engine.Next();
		engine.pending_permissions.emplace(request_id, std::move(pending));
		PendingEvent event{RI_PERMISSION_REQUESTED,
						   profile_,
						   id_,
						   0,
						   request_id,
						   static_cast<int>(RI_PERMISSION_DISPLAY_CAPTURE),
						   {},
						   origin_spec};
		engine.Emit(std::move(event));
		return;
	}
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

void Tab::CancelPendingPermissions(std::optional<content::GlobalRenderFrameHostId> rfh_id,
								   bool emit_cancelled) {
	struct PromptToDismiss {
		base::WeakPtr<SdkPermissionPrompt> prompt;
		base::WeakPtr<permissions::PermissionPrompt::Delegate> delegate;
	};
	struct CancelledNotice {
		ri_handle profile = 0;
		ri_handle tab = 0;
		uint64_t request_id = 0;
		std::string origin_spec;
	};
	auto &engine = Engine::Get();
	auto &pending = engine.pending_permissions;
	std::vector<content::MediaResponseCallback> to_deny_media;
	std::vector<PromptToDismiss> to_dismiss_prompts;
	std::vector<CancelledNotice> cancelled_notices;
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
				if (emit_cancelled) {
					cancelled_notices.push_back(
						{it->second.profile, it->second.tab, it->first, it->second.origin_spec});
				}
				if (it->second.callback)
					to_deny_media.push_back(std::move(it->second.callback));
				it = pending.erase(it);
				continue;
			}
		} else if (!rfh_id) {
			if (emit_cancelled) {
				cancelled_notices.push_back(
					{it->second.profile, it->second.tab, it->first, it->second.origin_spec});
			}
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
	for (auto &notice : cancelled_notices) {
		PendingEvent event{
			RI_PERMISSION_CANCELLED, notice.profile, notice.tab, 0,
			notice.request_id,		 RI_CANCELLED,	 {},		 std::move(notice.origin_spec)};
		engine.Emit(std::move(event));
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

	auto *remover = profile->GetBrowsingDataRemover();
	auto *tracker = EnsureBrowsingDataTracker(lease);
	auto *history_service =
		HistoryServiceFactory::GetForProfile(profile, ServiceAccessType::EXPLICIT_ACCESS);

	struct SiteClearAggregate {
		uint64_t failed_mask = 0;
	};
	auto aggregate = std::make_shared<SiteClearAggregate>();

	int pending_steps = 0;
	const bool will_clear_origin = remover != nullptr && !url::Origin::Create(*origin_url).opaque();
	const bool will_clear_cookies = remover != nullptr && origin_url->has_host();
	const bool will_clear_history = history_service != nullptr && lease->history_task_tracker;
	if (will_clear_origin)
		++pending_steps;
	if (will_clear_cookies)
		++pending_steps;
	if (will_clear_history)
		++pending_steps;

	const std::string origin_spec = origin_url->spec();
	if (pending_steps == 0) {
		EmitSiteDataCleared(profile_id, RI_SITE_DATA_SCOPE_ALL, origin_spec, true);
		return RI_OK;
	}

	base::RepeatingClosure barrier = base::BarrierClosure(
		pending_steps, base::BindOnce(
						   [](ri_handle target_profile_id, std::string target_origin,
							  std::shared_ptr<SiteClearAggregate> agg) {
							   EmitSiteDataCleared(target_profile_id, RI_SITE_DATA_SCOPE_ALL,
												   std::move(target_origin), agg->failed_mask == 0);
						   },
						   profile_id, origin_spec, aggregate));

	if (will_clear_origin) {
		const uint64_t origin_mask = content::BrowsingDataRemover::DATA_TYPE_DOM_STORAGE |
									 content::BrowsingDataRemover::DATA_TYPE_CACHE |
									 content::BrowsingDataRemover::DATA_TYPE_PREFETCH_CACHE |
									 content::BrowsingDataRemover::DATA_TYPE_PRERENDER_CACHE |
									 content::BrowsingDataRemover::DATA_TYPE_MEDIA_LICENSES |
									 chrome_browsing_data_remover::DATA_TYPE_SITE_USAGE_DATA |
									 chrome_browsing_data_remover::DATA_TYPE_PERSISTENT_PERMISSION;
		auto *obs = tracker->Track(remover, base::BindOnce(
												[](std::shared_ptr<SiteClearAggregate> agg,
												   base::RepeatingClosure done, uint64_t failed) {
													agg->failed_mask |= failed;
													done.Run();
												},
												aggregate, barrier));
		if (!ClearOriginBrowsingData(profile, *origin_url, origin_mask, obs))
			obs->OnBrowsingDataRemoverDone(0);
	}

	if (will_clear_cookies) {
		auto *obs = tracker->Track(remover, base::BindOnce(
												[](std::shared_ptr<SiteClearAggregate> agg,
												   base::RepeatingClosure done, uint64_t failed) {
													agg->failed_mask |= failed;
													done.Run();
												},
												aggregate, barrier));
		if (!ClearSiteCookiesInternal(profile, *origin_url, obs))
			obs->OnBrowsingDataRemoverDone(0);
	}

	if (will_clear_history) {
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
				   base::RepeatingClosure done, history::QueryResults results) {
					auto &profiles = Engine::Get().profiles;
					auto it = profiles.find(target_profile_id);
					if (it == profiles.end() || !it->second.profile) {
						done.Run();
						return;
					}
					auto *svc = HistoryServiceFactory::GetForProfile(
						it->second.profile, ServiceAccessType::EXPLICIT_ACCESS);
					if (!svc || !it->second.history_task_tracker) {
						done.Run();
						return;
					}
					std::set<GURL> urls_to_delete;
					for (const auto &row : results) {
						const GURL &candidate = row.url();
						if (candidate.is_valid() &&
							url::Origin::Create(candidate) == expected_origin) {
							urls_to_delete.insert(candidate);
						}
					}
					if (urls_to_delete.empty()) {
						done.Run();
						return;
					}
					svc->ExpireHistoryBetween(
						urls_to_delete, std::nullopt, base::Time(), base::Time(),
						/*user_initiated=*/true,
						base::BindOnce([](base::RepeatingClosure cb) { cb.Run(); }, done),
						it->second.history_task_tracker.get());
				},
				profile_id, target_origin, barrier),
			lease->history_task_tracker.get());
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
	auto *remover = lease->profile->GetBrowsingDataRemover();
	if (!remover)
		return RI_NOT_READY;
	const uint64_t cache_mask = content::BrowsingDataRemover::DATA_TYPE_CACHE |
								content::BrowsingDataRemover::DATA_TYPE_PREFETCH_CACHE |
								content::BrowsingDataRemover::DATA_TYPE_PRERENDER_CACHE;
	const std::string origin_spec = origin_url->spec();
	auto *obs = EnsureBrowsingDataTracker(lease)->Track(
		remover, base::BindOnce(
					 [](ri_handle target_profile_id, std::string target_origin, uint64_t failed) {
						 EmitSiteDataCleared(target_profile_id, RI_SITE_DATA_SCOPE_CACHE,
											 std::move(target_origin), failed == 0);
					 },
					 profile_id, origin_spec));
	if (!ClearOriginBrowsingData(lease->profile, *origin_url, cache_mask, obs)) {
		obs->OnBrowsingDataRemoverDone(0);
	}
	return RI_OK;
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
	auto *remover = lease->profile->GetBrowsingDataRemover();
	if (!remover)
		return RI_NOT_READY;
	const std::string origin_spec = origin_url->spec();
	auto *obs = EnsureBrowsingDataTracker(lease)->Track(
		remover, base::BindOnce(
					 [](ri_handle target_profile_id, std::string target_origin, uint64_t failed) {
						 EmitSiteDataCleared(target_profile_id, RI_SITE_DATA_SCOPE_COOKIES,
											 std::move(target_origin), failed == 0);
					 },
					 profile_id, origin_spec));
	if (!ClearSiteCookiesInternal(lease->profile, *origin_url, obs)) {
		obs->OnBrowsingDataRemoverDone(0);
	}
	return RI_OK;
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
	if (!history_service || !lease->history_task_tracker)
		return RI_NOT_READY;
	const std::string url_spec = parsed.spec();
	history_service->ExpireHistoryBetween(
		{parsed}, std::nullopt, base::Time(), base::Time(), /*user_initiated=*/true,
		base::BindOnce(
			[](ri_handle target_profile_id, std::string deleted_url) {
				EmitHistoryCleared(target_profile_id, /*clear_all=*/false, std::move(deleted_url),
								   /*succeeded=*/true);
			},
			profile_id, url_spec),
		lease->history_task_tracker.get());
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
		auto *obs = EnsureBrowsingDataTracker(lease)->Track(
			remover, base::BindOnce(
						 [](ri_handle target_profile_id, uint64_t failed) {
							 EmitHistoryCleared(target_profile_id, /*clear_all=*/true, {},
												failed == 0);
						 },
						 profile_id));
		remover->RemoveAndReply(base::Time(), base::Time::Max(),
								chrome_browsing_data_remover::DATA_TYPE_HISTORY,
								chrome_browsing_data_remover::ALL_ORIGIN_TYPES, obs);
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
	// Fetch one extra lookahead row so we can distinguish a clean boundary from
	// entries sharing the exact microsecond timestamp of the page tail.
	options.max_count = static_cast<int>(effective_max_count) + 1;
	options.duplicate_policy = history::QueryOptions::REMOVE_DUPLICATES_PER_DAY;
	options.policy_for_404_visits = history::VisitQuery404sPolicy::kExclude404s;
	options.visit_order = history::QueryOptions::RECENT_FIRST;
	if (end_time_us > 0) {
		options.end_time = base::Time::UnixEpoch() + base::Microseconds(end_time_us);
	}

	const std::u16string text_query = base::UTF8ToUTF16(query_utf8);
	service_->QueryHistory(text_query, options,
						   base::BindOnce(&HistorySession::OnHistoryResults, weak_.GetWeakPtr(),
										  request_epoch, request, query_utf8, end_time_us,
										  effective_max_count),
						   &tracker_);
}

void HistorySession::Cancel() {
	++epoch_;
	tracker_.TryCancelAll();
}

void HistorySession::OnHistoryResults(uint64_t request_epoch, uint64_t request,
									  std::string query_utf8, int64_t requested_end_time_us,
									  uint32_t effective_max_count, history::QueryResults results) {
	if (request_epoch != epoch_)
		return;
	std::vector<OwnedEntry> all_valid;
	all_valid.reserve(results.size());
	for (const auto &row : results) {
		if (!row.url().is_valid())
			continue;
		const int64_t visit_time_us = (row.visit_time() - base::Time::UnixEpoch()).InMicroseconds();
		all_valid.push_back(OwnedEntry{
			row.url().spec(),
			base::UTF16ToUTF8(row.title()),
			visit_time_us,
			std::max<int32_t>(1, row.visit_count()),
		});
	}

	if (all_valid.size() <= effective_max_count) {
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE,
			base::BindOnce(&HistorySession::Deliver, weak_.GetWeakPtr(), request_epoch, request,
						   std::move(all_valid), /*next_end_time_us=*/0, /*has_more=*/false));
		return;
	}

	const int64_t peek_time_us = all_valid[effective_max_count].visit_time_us;
	std::vector<OwnedEntry> page_entries(
		std::make_move_iterator(all_valid.begin()),
		std::make_move_iterator(all_valid.begin() + effective_max_count));
	int64_t oldest_visit_time_us = page_entries.front().visit_time_us;
	for (const auto &entry : page_entries) {
		if (entry.visit_time_us < oldest_visit_time_us)
			oldest_visit_time_us = entry.visit_time_us;
	}

	// If the lookahead entry shares the exact microsecond boundary timestamp,
	// expand that single microsecond completely so exclusive end_time paging
	// never skips sibling entries at the same timestamp.
	if (peek_time_us == oldest_visit_time_us && service_) {
		history::QueryOptions boundary_options;
		boundary_options.max_count = 0;
		boundary_options.duplicate_policy = history::QueryOptions::REMOVE_DUPLICATES_PER_DAY;
		boundary_options.policy_for_404_visits = history::VisitQuery404sPolicy::kExclude404s;
		boundary_options.visit_order = history::QueryOptions::RECENT_FIRST;
		boundary_options.begin_time =
			base::Time::UnixEpoch() + base::Microseconds(oldest_visit_time_us);
		boundary_options.end_time =
			base::Time::UnixEpoch() + base::Microseconds(oldest_visit_time_us + 1);
		service_->QueryHistory(base::UTF8ToUTF16(query_utf8), boundary_options,
							   base::BindOnce(&HistorySession::OnBoundaryHistoryResults,
											  weak_.GetWeakPtr(), request_epoch, request,
											  std::move(page_entries), oldest_visit_time_us),
							   &tracker_);
		return;
	}

	const bool can_advance =
		oldest_visit_time_us > 0 &&
		(requested_end_time_us == 0 || oldest_visit_time_us < requested_end_time_us);
	const bool has_more = !page_entries.empty() && can_advance;
	const int64_t next_end_time_us = has_more ? oldest_visit_time_us : 0;
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE, base::BindOnce(&HistorySession::Deliver, weak_.GetWeakPtr(), request_epoch,
								  request, std::move(page_entries), next_end_time_us, has_more));
}

void HistorySession::OnBoundaryHistoryResults(uint64_t request_epoch, uint64_t request,
											  std::vector<OwnedEntry> base_entries,
											  int64_t boundary_time_us,
											  history::QueryResults boundary_results) {
	if (request_epoch != epoch_)
		return;
	std::set<std::string> seen_at_boundary;
	for (const auto &entry : base_entries) {
		if (entry.visit_time_us == boundary_time_us)
			seen_at_boundary.insert(entry.url);
	}
	for (const auto &row : boundary_results) {
		if (!row.url().is_valid())
			continue;
		const int64_t visit_time_us = (row.visit_time() - base::Time::UnixEpoch()).InMicroseconds();
		if (visit_time_us != boundary_time_us)
			continue;
		const std::string spec = row.url().spec();
		if (!seen_at_boundary.insert(spec).second)
			continue;
		base_entries.push_back(OwnedEntry{
			spec,
			base::UTF16ToUTF8(row.title()),
			visit_time_us,
			std::max<int32_t>(1, row.visit_count()),
		});
	}
	const bool has_more = boundary_time_us > 0;
	const int64_t next_end_time_us = has_more ? boundary_time_us : 0;
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE, base::BindOnce(&HistorySession::Deliver, weak_.GetWeakPtr(), request_epoch,
								  request, std::move(base_entries), next_end_time_us, has_more));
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
