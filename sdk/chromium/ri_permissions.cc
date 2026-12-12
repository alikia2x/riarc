#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "chrome/browser/content_settings/host_content_settings_map_factory.h"
#include "chrome/browser/media/webrtc/media_capture_devices_dispatcher.h"
#include "chrome/browser/profiles/profile.h"
#include "components/content_settings/core/browser/host_content_settings_map.h"
#include "components/content_settings/core/common/content_settings.h"
#include "components/content_settings/core/common/content_settings_types.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/web_contents.h"
#include "third_party/blink/public/mojom/mediastream/media_stream.mojom.h"
#include "url/origin.h"
#include <optional>
#include <utility>
#include <vector>

namespace riarc::sdk {
namespace {

std::optional<ContentSettingsType> MediaContentSettingType(ri_permission_type type) {
	switch (type) {
	case RI_PERMISSION_AUDIO_CAPTURE:
		return ContentSettingsType::MEDIASTREAM_MIC;
	case RI_PERMISSION_VIDEO_CAPTURE:
		return ContentSettingsType::MEDIASTREAM_CAMERA;
	default:
		return std::nullopt;
	}
}

void GrantMediaAccess(content::WebContents *contents, const content::MediaStreamRequest &request,
					  content::MediaResponseCallback callback,
					  const std::vector<ri_permission_type> &persist_types,
					  const std::vector<ri_permission_type> &allow_once_types) {
	HostContentSettingsMap *settings_map = nullptr;
	std::vector<std::pair<ContentSettingsType, ContentSetting>> restore_settings;
	if (auto *profile_ptr = Profile::FromBrowserContext(contents->GetBrowserContext()))
		settings_map = HostContentSettingsMapFactory::GetForProfile(profile_ptr);
	if (settings_map && request.security_origin.is_valid()) {
		for (ri_permission_type type : persist_types) {
			if (auto cs_type = MediaContentSettingType(type)) {
				settings_map->SetContentSettingDefaultScope(request.security_origin,
															request.security_origin, *cs_type,
															CONTENT_SETTING_ALLOW);
			}
		}
		for (ri_permission_type type : allow_once_types) {
			if (auto cs_type = MediaContentSettingType(type)) {
				const ContentSetting prev = settings_map->GetContentSetting(
					request.security_origin, request.security_origin, *cs_type);
				restore_settings.emplace_back(*cs_type, prev);
				settings_map->SetContentSettingDefaultScope(request.security_origin,
															request.security_origin, *cs_type,
															CONTENT_SETTING_ALLOW);
			}
		}
	}
	MediaCaptureDevicesDispatcher::GetInstance()->ProcessMediaAccessRequest(
		contents, request, std::move(callback), nullptr);
	if (settings_map && request.security_origin.is_valid()) {
		for (const auto &[cs_type, prev] : restore_settings) {
			const ContentSetting restore =
				(prev == CONTENT_SETTING_ASK) ? CONTENT_SETTING_DEFAULT : prev;
			settings_map->SetContentSettingDefaultScope(request.security_origin,
														request.security_origin, cs_type, restore);
		}
	}
}

} // namespace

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
			const ContentSetting audio_setting =
				settings_map->GetContentSetting(request.security_origin, request.security_origin,
												ContentSettingsType::MEDIASTREAM_MIC);
			if (audio_setting == CONTENT_SETTING_BLOCK) {
				std::move(callback).Run(blink::mojom::StreamDevicesSet(),
										blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED,
										nullptr);
				return;
			}
			audio_allowed = (audio_setting == CONTENT_SETTING_ALLOW);
		}
		if (wants_video) {
			const ContentSetting video_setting =
				settings_map->GetContentSetting(request.security_origin, request.security_origin,
												ContentSettingsType::MEDIASTREAM_CAMERA);
			if (video_setting == CONTENT_SETTING_BLOCK) {
				std::move(callback).Run(blink::mojom::StreamDevicesSet(),
										blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED,
										nullptr);
				return;
			}
			video_allowed = (video_setting == CONTENT_SETTING_ALLOW);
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
	PendingPermissionRequest pending{profile_, id_, request, std::move(callback),
									 {},	   {},	{},		 origin_spec};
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
	std::vector<content::MediaResponseCallback> to_deny;
	for (auto &[_, pending] : pending_permissions)
		to_deny.push_back(std::move(pending.callback));
	pending_permissions.clear();
	for (auto &cb : to_deny) {
		std::move(cb).Run(blink::mojom::StreamDevicesSet(),
						  blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
	}
}

void Tab::CancelPendingPermissions(std::optional<content::GlobalRenderFrameHostId> rfh_id) {
	auto &pending = Engine::Get().pending_permissions;
	std::vector<content::MediaResponseCallback> to_deny;
	for (auto it = pending.begin(); it != pending.end();) {
		const bool matches_tab = it->second.tab == id_;
		const bool matches_rfh = !rfh_id || content::GlobalRenderFrameHostId(
												it->second.request.render_process_id,
												it->second.request.render_frame_id) == *rfh_id;
		if (matches_tab && matches_rfh) {
			to_deny.push_back(std::move(it->second.callback));
			it = pending.erase(it);
		} else {
			++it;
		}
	}
	for (auto &cb : to_deny) {
		std::move(cb).Run(blink::mojom::StreamDevicesSet(),
						  blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
	}
}

ri_status TabRespondPermission(uint64_t request_id, ri_permission_decision decision) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (decision != RI_PERMISSION_DENY && decision != RI_PERMISSION_ALLOW_ONCE &&
		decision != RI_PERMISSION_ALLOW_PERSISTENT)
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.pending_permissions.find(request_id);
	if (it == e.pending_permissions.end())
		return RI_INVALID_HANDLE;
	PendingPermissionRequest pending = std::move(it->second);
	e.pending_permissions.erase(it);
	auto *tab = e.FindTab(pending.tab);
	if (!tab) {
		std::move(pending.callback)
			.Run(blink::mojom::StreamDevicesSet(),
				 blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
		return RI_INVALID_HANDLE;
	}
	if (decision == RI_PERMISSION_DENY) {
		std::move(pending.callback)
			.Run(blink::mojom::StreamDevicesSet(),
				 blink::mojom::MediaStreamRequestResult::PERMISSION_DENIED, nullptr);
		return RI_OK;
	}
	const ri_permission_type current_type = pending.remaining_types.front();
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
	GrantMediaAccess(tab->contents(), pending.request, std::move(pending.callback),
					 pending.persist_types, pending.allow_once_types);
	return RI_OK;
}

} // namespace riarc::sdk
