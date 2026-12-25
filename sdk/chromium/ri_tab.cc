#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/base64.h"
#include "base/containers/span.h"
#include "base/files/file_path.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/json/json_reader.h"
#include "base/json/json_writer.h"
#include "base/process/kill.h"
#include "base/strings/string_util.h"
#include "base/strings/string_view_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/bind_post_task.h"
#include "base/task/single_thread_task_runner.h"
#include "base/task/thread_pool.h"
#include "base/time/time.h"
#include "base/values.h"
#include "chrome/browser/autocomplete/shortcuts_backend_factory.h"
#include "chrome/browser/content_settings/page_specific_content_settings_delegate.h"
#include "chrome/browser/extensions/api/web_navigation/web_navigation_tab_observer.h"
#include "chrome/browser/extensions/app_tab_helper.h"
#include "chrome/browser/extensions/tab_helper.h"
#include "chrome/browser/favicon/favicon_utils.h"
#include "chrome/browser/file_select_helper.h"
#include "chrome/browser/history/history_tab_helper.h"
#include "chrome/browser/password_manager/chrome_password_manager_client.h"
#include "chrome/browser/permissions/one_time_permissions_tracker_helper.h"
#include "chrome/browser/picture_in_picture/picture_in_picture_window_manager.h"
#include "chrome/browser/printing/print_view_manager_common.h"
#include "chrome/browser/printing/printing_init.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/sessions/session_tab_helper_factory.h"
#include "chrome/browser/ui/autofill/autofill_client_provider.h"
#include "chrome/browser/ui/autofill/autofill_client_provider_factory.h"
#include "chrome/browser/ui/omnibox/chrome_omnibox_client.h"
#include "chrome/browser/ui/passwords/manage_passwords_ui_controller.h"
#include "chrome/browser/ui/prefs/prefs_tab_helper.h"
#include "chrome/browser/ui/recently_audible_helper.h"
#include "components/content_settings/browser/page_specific_content_settings.h"
#include "components/favicon/content/content_favicon_driver.h"
#include "components/infobars/content/content_infobar_manager.h"
#include "components/input/native_web_keyboard_event.h"
#include "components/omnibox/browser/shortcuts_backend.h"
#include "components/permissions/permission_request_manager.h"
#include "components/security_state/content/content_utils.h"
#include "components/security_state/core/security_state.h"
#include "components/viz/common/frame_sinks/copy_output_result.h"
#include "components/zoom/zoom_controller.h"
#include "content/public/browser/browser_task_traits.h"
#include "content/public/browser/browser_thread.h"
#include "content/public/browser/devtools_agent_host.h"
#include "content/public/browser/devtools_agent_host_client.h"
#include "content/public/browser/favicon_status.h"
#include "content/public/browser/file_select_listener.h"
#include "content/public/browser/host_zoom_map.h"
#include "content/public/browser/keyboard_event_processing_result.h"
#include "content/public/browser/navigation_entry.h"
#include "content/public/browser/navigation_handle.h"
#include "content/public/browser/navigation_throttle_registry.h"
#include "content/public/browser/page_navigator.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_process_host.h"
#include "content/public/browser/render_widget_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/save_page_type.h"
#include "content/public/browser/site_instance.h"
#include "content/public/browser/ssl_status.h"
#include "content/public/browser/web_contents.h"
#include "content/public/common/isolated_world_ids.h"
#include "content/public/common/referrer.h"
#include "content/public/common/stop_find_action.h"
#include "extensions/browser/view_type_utils.h"
#include "extensions/common/mojom/view_type.mojom.h"
#include "net/base/url_util.h"
#include "net/cert/cert_status_flags.h"
#include "net/cert/x509_certificate.h"
#include "net/cert/x509_util.h"
#include "printing/buildflags/buildflags.h"
#include "riarc/sdk/chromium/ri_browser_host.h"
#include "riarc/sdk/chromium/ri_chrome_main_extra_parts.h"
#include "riarc/sdk/chromium/ri_platform.h"
#include "skia/ext/image_operations.h"
#include "third_party/blink/public/common/page/page_zoom.h"
#include "third_party/blink/public/mojom/frame/find_in_page.mojom.h"
#include "third_party/skia/include/core/SkBitmap.h"
#include "third_party/skia/include/core/SkColor.h"
#include "third_party/skia/include/core/SkRect.h"
#include "ui/base/page_transition_types.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/geometry/rect.h"
#include "ui/gfx/geometry/size.h"
#include "ui/gfx/image/image.h"
#include "url/gurl.h"
#include "url/url_constants.h"
#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstddef>
#include <limits>
#include <memory>
#include <string_view>
#include <utility>

namespace riarc::sdk {
namespace {

int PopupDispositionCode(WindowOpenDisposition disposition) {
	switch (disposition) {
	case WindowOpenDisposition::kNewBackgroundTab:
		return 1;
	case WindowOpenDisposition::kNewPopup:
		return 2;
	case WindowOpenDisposition::kNewWindow:
		return 3;
	default:
		return 0;
	}
}

bool ParsePNGDimensions(const std::vector<uint8_t> &png, int32_t *out_width, int32_t *out_height) {
	static constexpr uint8_t kSignature[8] = {0x89, 'P', 'N', 'G', '\r', '\n', 0x1a, '\n'};
	if (png.size() < 24)
		return false;
	if (!std::equal(std::begin(kSignature), std::end(kSignature), png.begin()))
		return false;
	if (png[12] != 'I' || png[13] != 'H' || png[14] != 'D' || png[15] != 'R')
		return false;
	const uint32_t width = (static_cast<uint32_t>(png[16]) << 24) |
						   (static_cast<uint32_t>(png[17]) << 16) |
						   (static_cast<uint32_t>(png[18]) << 8) | static_cast<uint32_t>(png[19]);
	const uint32_t height = (static_cast<uint32_t>(png[20]) << 24) |
							(static_cast<uint32_t>(png[21]) << 16) |
							(static_cast<uint32_t>(png[22]) << 8) | static_cast<uint32_t>(png[23]);
	if (width == 0 || height == 0 ||
		width > static_cast<uint32_t>(std::numeric_limits<int32_t>::max()) ||
		height > static_cast<uint32_t>(std::numeric_limits<int32_t>::max()))
		return false;
	*out_width = static_cast<int32_t>(width);
	*out_height = static_cast<int32_t>(height);
	return true;
}

bool ThemeColorsEqual(const ri_theme_color &a, const ri_theme_color &b) {
	return a.has_color == b.has_color && a.r == b.r && a.g == b.g && a.b == b.b && a.a == b.a &&
		   a.has_theme_color == b.has_theme_color && a.theme_r == b.theme_r &&
		   a.theme_g == b.theme_g && a.theme_b == b.theme_b && a.theme_a == b.theme_a &&
		   a.has_background_color == b.has_background_color && a.background_r == b.background_r &&
		   a.background_g == b.background_g && a.background_b == b.background_b &&
		   a.background_a == b.background_a;
}

struct EncodedCaptureResult {
	ri_status status = RI_FAILED;
	std::vector<uint8_t> png;
	int32_t width = 0;
	int32_t height = 0;
};

EncodedCaptureResult EncodeBitmapToPNGTask(std::shared_ptr<std::atomic<bool>> cancelled,
										   SkBitmap bitmap) {
	if (cancelled->load(std::memory_order_relaxed))
		return {RI_CANCELLED, {}, 0, 0};
	if (bitmap.drawsNothing() || bitmap.width() <= 0 || bitmap.height() <= 0)
		return {RI_FAILED, {}, 0, 0};
	const int32_t width = bitmap.width();
	const int32_t height = bitmap.height();
	auto png = gfx::PNGCodec::EncodeBGRASkBitmap(bitmap, false);
	if (cancelled->load(std::memory_order_relaxed))
		return {RI_CANCELLED, {}, 0, 0};
	if (!png || png->empty())
		return {RI_FAILED, {}, 0, 0};
	return {RI_OK, std::move(*png), width, height};
}

EncodedCaptureResult TransformViewportPNGTask(std::shared_ptr<std::atomic<bool>> cancelled,
											  std::vector<uint8_t> encoded, bool crop,
											  gfx::Rect clip_rect, gfx::Size view_size,
											  double fallback_dsf, int32_t target_width,
											  int32_t target_height) {
	if (cancelled->load(std::memory_order_relaxed))
		return {RI_CANCELLED, {}, 0, 0};
	SkBitmap bitmap = gfx::PNGCodec::Decode(encoded);
	if (bitmap.drawsNothing() || bitmap.width() <= 0 || bitmap.height() <= 0)
		return {RI_FAILED, {}, 0, 0};
	if (crop) {
		double scale_x = 1.0;
		double scale_y = 1.0;
		if (!view_size.IsEmpty()) {
			scale_x = static_cast<double>(bitmap.width()) / view_size.width();
			scale_y = static_cast<double>(bitmap.height()) / view_size.height();
		} else if (fallback_dsf > 0.0) {
			scale_x = fallback_dsf;
			scale_y = fallback_dsf;
		}
		gfx::Rect pixel_rect(static_cast<int>(std::lround(clip_rect.x() * scale_x)),
							 static_cast<int>(std::lround(clip_rect.y() * scale_y)),
							 static_cast<int>(std::lround(clip_rect.width() * scale_x)),
							 static_cast<int>(std::lround(clip_rect.height() * scale_y)));
		pixel_rect.Intersect(gfx::Rect(bitmap.width(), bitmap.height()));
		if (pixel_rect.IsEmpty())
			return {RI_INVALID_ARGUMENT, {}, 0, 0};
		SkBitmap cropped;
		if (!bitmap.extractSubset(&cropped,
								  SkIRect::MakeXYWH(pixel_rect.x(), pixel_rect.y(),
													pixel_rect.width(), pixel_rect.height()))) {
			return {RI_FAILED, {}, 0, 0};
		}
		bitmap = std::move(cropped);
	}
	if (target_width > 0 && target_height > 0 &&
		(bitmap.width() != target_width || bitmap.height() != target_height)) {
		bitmap = skia::ImageOperations::Resize(bitmap, skia::ImageOperations::RESIZE_GOOD,
											   target_width, target_height);
		if (bitmap.drawsNothing())
			return {RI_FAILED, {}, 0, 0};
	}
	if (cancelled->load(std::memory_order_relaxed))
		return {RI_CANCELLED, {}, 0, 0};
	const int32_t width = bitmap.width();
	const int32_t height = bitmap.height();
	auto png = gfx::PNGCodec::EncodeBGRASkBitmap(bitmap, false);
	if (cancelled->load(std::memory_order_relaxed))
		return {RI_CANCELLED, {}, 0, 0};
	if (!png || png->empty())
		return {RI_FAILED, {}, 0, 0};
	return {RI_OK, std::move(*png), width, height};
}

} // namespace

class TabCaptureOperation final : public content::DevToolsAgentHostClient {
public:
	TabCaptureOperation(base::WeakPtr<Tab> tab, uint64_t generation, uint64_t request_id,
						const ri_capture_options &options, ri_capture_callback callback,
						void *context, base::ScopedClosureRunner capturer_handle)
		: tab_(std::move(tab)), generation_(generation), request_id_(request_id), options_(options),
		  callback_(callback), context_(context), capturer_handle_(std::move(capturer_handle)) {}

	~TabCaptureOperation() override {
		cancelled_->store(true, std::memory_order_relaxed);
		DetachAgentHost();
	}

	ri_capture_callback callback() const { return callback_; }
	void *context() const { return context_; }
	uint64_t generation() const { return generation_; }
	uint64_t request_id() const { return request_id_; }

	void Start(content::WebContents *contents) {
		if (options_.mode == RI_CAPTURE_VIEWPORT) {
			StartViewportCapture(contents);
		} else {
			StartCdpCapture(contents);
		}
	}

	void DispatchProtocolMessage(content::DevToolsAgentHost *,
								 base::span<const uint8_t> message) override {
		if (completed_)
			return;
		auto parsed = base::JSONReader::ReadDict(base::as_string_view(message),
												 base::JSON_PARSE_CHROMIUM_EXTENSIONS);
		if (!parsed)
			return;
		const std::optional<int> id = parsed->FindInt("id");
		if (!id)
			return;
		if (*id == kCdpIdSetMetrics) {
			if (parsed->FindDict("error")) {
				PostCompletion(RI_FAILED, {}, 0, 0);
				return;
			}
			emulation_applied_ = true;
			SendCaptureScreenshot(/*beyond_viewport=*/false);
			return;
		}
		if (*id == kCdpIdCaptureScreenshot) {
			const bool needs_viewport_transform =
				crop_cdp_viewport_ ||
				(options_.mode == RI_CAPTURE_VIEWPORT && options_.target_pixel_width > 0 &&
				 options_.target_pixel_height > 0);
			if (needs_viewport_transform && !emulation_applied_) {
				if (!parsed->FindDict("error")) {
					if (const auto *result = parsed->FindDict("result")) {
						if (const auto *data_b64 = result->FindString("data")) {
							if (auto decoded = base::Base64Decode(*data_b64)) {
								double fallback_dsf = 1.0;
								if (tab_ && tab_->contents() &&
									tab_->contents()->GetRenderWidgetHostView()) {
									const double dsf = tab_->contents()
														   ->GetRenderWidgetHostView()
														   ->GetDeviceScaleFactor();
									if (dsf > 0.0)
										fallback_dsf = dsf;
								}
								DetachAgentHost();
								capturer_handle_.RunAndReset();
								base::ThreadPool::PostTaskAndReplyWithResult(
									FROM_HERE,
									{base::TaskPriority::USER_VISIBLE,
									 base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
									base::BindOnce(&TransformViewportPNGTask, cancelled_,
												   std::move(*decoded), crop_cdp_viewport_,
												   viewport_clip_rect_, viewport_view_size_,
												   fallback_dsf, options_.target_pixel_width,
												   options_.target_pixel_height),
									base::BindOnce(&TabCaptureOperation::OnEncodeFinished,
												   weak_.GetWeakPtr()));
								return;
							}
						}
					}
				}
				PostCompletion(RI_FAILED, {}, 0, 0);
				return;
			}
			ri_status status = RI_FAILED;
			std::vector<uint8_t> png;
			int32_t width = 0;
			int32_t height = 0;
			if (!parsed->FindDict("error")) {
				if (const auto *result = parsed->FindDict("result")) {
					if (const auto *data_b64 = result->FindString("data")) {
						if (auto decoded = base::Base64Decode(*data_b64)) {
							if (ParsePNGDimensions(*decoded, &width, &height)) {
								png = std::move(*decoded);
								status = RI_OK;
							}
						}
					}
				}
			}
			if (emulation_applied_) {
				pending_status_ = status;
				pending_png_ = std::move(png);
				pending_width_ = width;
				pending_height_ = height;
				SendClearMetrics();
				return;
			}
			PostCompletion(status, std::move(png), width, height);
			return;
		}
		if (*id == kCdpIdClearMetrics) {
			emulation_applied_ = false;
			PostCompletion(pending_status_, std::move(pending_png_), pending_width_,
						   pending_height_);
			return;
		}
	}

	void AgentHostClosed(content::DevToolsAgentHost *) override {
		agent_host_ = nullptr;
		emulation_applied_ = false;
		if (!completed_)
			PostCompletion(RI_CANCELLED, {}, 0, 0);
	}

	std::string GetTypeForMetrics() override { return "Other"; }

private:
	static constexpr int kCdpIdSetMetrics = 1;
	static constexpr int kCdpIdCaptureScreenshot = 2;
	static constexpr int kCdpIdClearMetrics = 3;

	void DetachAgentHost() {
		if (agent_host_) {
			auto host = std::move(agent_host_);
			host->DetachClient(this);
		}
	}

	void StartViewportCapture(content::WebContents *contents) {
		auto *view = contents->GetRenderWidgetHostView();
		if (!view) {
			PostCompletion(RI_NOT_READY, {}, 0, 0);
			return;
		}
		gfx::Rect src_rect;
		const gfx::Size view_size = view->GetViewBounds().size();
		viewport_view_size_ = view_size;
		const bool has_clip = options_.clip_width > 0.0 && options_.clip_height > 0.0;
		if (has_clip) {
			src_rect = gfx::Rect(static_cast<int>(std::lround(options_.clip_x)),
								 static_cast<int>(std::lround(options_.clip_y)),
								 static_cast<int>(std::lround(options_.clip_width)),
								 static_cast<int>(std::lround(options_.clip_height)));
			if (!view_size.IsEmpty())
				src_rect.Intersect(gfx::Rect(view_size));
			if (src_rect.IsEmpty()) {
				PostCompletion(RI_INVALID_ARGUMENT, {}, 0, 0);
				return;
			}
			viewport_clip_rect_ = src_rect;
		}
		gfx::Size output_size;
		if (options_.target_pixel_width > 0 && options_.target_pixel_height > 0) {
			output_size = gfx::Size(options_.target_pixel_width, options_.target_pixel_height);
		}
		view->CopyFromSurface(
			src_rect, output_size, base::Seconds(10),
			base::BindPostTask(content::GetUIThreadTaskRunner({}),
							   base::BindOnce(&TabCaptureOperation::OnCopyFromSurface,
											  weak_.GetWeakPtr(), has_clip)));
	}

	void OnCopyFromSurface(bool has_clip, const content::CopyFromSurfaceResult &result) {
		if (completed_)
			return;
		if (result.has_value() && !result->bitmap.drawsNothing()) {
			capturer_handle_.RunAndReset();
			SkBitmap bitmap = result->bitmap;
			bitmap.setImmutable();
			base::ThreadPool::PostTaskAndReplyWithResult(
				FROM_HERE,
				{base::TaskPriority::USER_VISIBLE, base::TaskShutdownBehavior::SKIP_ON_SHUTDOWN},
				base::BindOnce(&EncodeBitmapToPNGTask, cancelled_, std::move(bitmap)),
				base::BindOnce(&TabCaptureOperation::OnEncodeFinished, weak_.GetWeakPtr()));
			return;
		}
		// Fall back to CDP Page.captureScreenshot (which forces a redraw) when
		// the surface is not yet presented (e.g., background/occluded windows).
		if (tab_ && tab_->contents()) {
			StartCdpViewportFallback(tab_->contents(), has_clip);
			return;
		}
		PostCompletion(RI_FAILED, {}, 0, 0);
	}

	void OnEncodeFinished(EncodedCaptureResult encoded) {
		if (completed_)
			return;
		PostCompletion(encoded.status, std::move(encoded.png), encoded.width, encoded.height);
	}

	void StartCdpViewportFallback(content::WebContents *contents, bool has_clip) {
		agent_host_ = content::DevToolsAgentHost::GetOrCreateFor(contents);
		if (!agent_host_ || !agent_host_->AttachClient(this)) {
			agent_host_ = nullptr;
			PostCompletion(RI_FAILED, {}, 0, 0);
			return;
		}
		if (auto *view = contents->GetRenderWidgetHostView()) {
			const gfx::Size live_size = view->GetViewBounds().size();
			if (!live_size.IsEmpty())
				viewport_view_size_ = live_size;
		}
		// Capture the visible viewport without CDP clip (which uses document-origin
		// CSS coordinates and mismatches scrolled/zoomed view-local DIPs) and crop
		// or resize the encoded viewport bitmap off-thread.
		crop_cdp_viewport_ = has_clip;
		SendCaptureScreenshot(/*beyond_viewport=*/false);
	}

	void StartCdpCapture(content::WebContents *contents) {
		agent_host_ = content::DevToolsAgentHost::GetOrCreateFor(contents);
		if (!agent_host_ || !agent_host_->AttachClient(this)) {
			agent_host_ = nullptr;
			PostCompletion(RI_FAILED, {}, 0, 0);
			return;
		}
		if (options_.mode == RI_CAPTURE_FULL_PAGE) {
			SendCaptureScreenshot(/*beyond_viewport=*/true);
		} else if (options_.mode == RI_CAPTURE_PORTRAIT) {
			const int width = options_.portrait_width > 0 ? options_.portrait_width : 390;
			const int height = options_.portrait_height > 0 ? options_.portrait_height : 844;
			const double dsf =
				options_.device_scale_factor > 0.0 ? options_.device_scale_factor : 0.0;
			base::DictValue orientation;
			orientation.Set("type", "portraitPrimary");
			orientation.Set("angle", 0);
			base::DictValue params;
			params.Set("width", width);
			params.Set("height", height);
			params.Set("deviceScaleFactor", dsf);
			params.Set("mobile", true);
			params.Set("dontSetVisibleSize", true);
			params.Set("screenOrientation", std::move(orientation));
			SendCommand(kCdpIdSetMetrics, "Emulation.setDeviceMetricsOverride", std::move(params));
		} else {
			PostCompletion(RI_INVALID_ARGUMENT, {}, 0, 0);
		}
	}

	void SendCaptureScreenshot(bool beyond_viewport) {
		base::DictValue params;
		params.Set("format", "png");
		params.Set("fromSurface", true);
		params.Set("captureBeyondViewport", beyond_viewport);
		SendCommand(kCdpIdCaptureScreenshot, "Page.captureScreenshot", std::move(params));
	}

	void SendClearMetrics() {
		SendCommand(kCdpIdClearMetrics, "Emulation.clearDeviceMetricsOverride", base::DictValue());
	}

	void SendCommand(int id, const char *method, base::DictValue params) {
		if (!agent_host_) {
			PostCompletion(RI_FAILED, {}, 0, 0);
			return;
		}
		base::DictValue message;
		message.Set("id", id);
		message.Set("method", method);
		message.Set("params", std::move(params));
		std::string json;
		if (!base::JSONWriter::Write(message, &json)) {
			PostCompletion(RI_FAILED, {}, 0, 0);
			return;
		}
		agent_host_->DispatchProtocolMessage(this, base::as_byte_span(json));
	}

	void PostCompletion(ri_status status, std::vector<uint8_t> png, int32_t width, int32_t height) {
		if (completed_)
			return;
		completed_ = true;
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE, base::BindOnce(&Tab::FinishCaptureOperation, tab_, generation_, request_id_,
									  status, std::move(png), width, height));
	}

	base::WeakPtr<Tab> tab_;
	uint64_t generation_ = 0;
	uint64_t request_id_ = 0;
	ri_capture_options options_{};
	ri_capture_callback callback_ = nullptr;
	raw_ptr<void> context_ = nullptr;
	base::ScopedClosureRunner capturer_handle_;
	scoped_refptr<content::DevToolsAgentHost> agent_host_;
	bool emulation_applied_ = false;
	bool crop_cdp_viewport_ = false;
	bool completed_ = false;
	gfx::Rect viewport_clip_rect_;
	gfx::Size viewport_view_size_;
	ri_status pending_status_ = RI_FAILED;
	std::vector<uint8_t> pending_png_;
	int32_t pending_width_ = 0;
	int32_t pending_height_ = 0;
	std::shared_ptr<std::atomic<bool>> cancelled_ = std::make_shared<std::atomic<bool>>(false);
	base::WeakPtrFactory<TabCaptureOperation> weak_{this};
};

RiNavigationPolicyThrottle::RiNavigationPolicyThrottle(
	content::NavigationThrottleRegistry &registry, base::WeakPtr<Tab> tab, ri_handle profile_id,
	ri_handle tab_id, int64_t navigation_id, std::string tab_visible_url)
	: content::NavigationThrottle(registry), tab_(std::move(tab)), profile_id_(profile_id),
	  tab_id_(tab_id), navigation_id_(navigation_id), tab_visible_url_(std::move(tab_visible_url)) {
}

RiNavigationPolicyThrottle::~RiNavigationPolicyThrottle() {
	CancelRegistration();
}

content::NavigationThrottle::ThrottleCheckResult
RiNavigationPolicyThrottle::RequestPolicyOrProceed(bool is_start) {
	CancelRegistration();
	auto &e = Engine::Get();
	if (!e.callback) {
		if (is_start && tab_)
			tab_->CommitDeferredNavigationStart(navigation_id_, navigation_handle()->GetURL());
		return PROCEED;
	}
	request_id_ = e.Next();
	e.pending_navigation_policies.emplace(request_id_, weak_.GetWeakPtr());
	PendingEvent event{RI_NAVIGATION_POLICY_REQUESTED,
					   profile_id_,
					   tab_id_,
					   0,
					   request_id_,
					   0,
					   tab_visible_url_,
					   navigation_handle()->GetURL().spec()};
	e.Emit(std::move(event));
	return DEFER;
}

content::NavigationThrottle::ThrottleCheckResult RiNavigationPolicyThrottle::WillStartRequest() {
	return RequestPolicyOrProceed(true);
}

content::NavigationThrottle::ThrottleCheckResult RiNavigationPolicyThrottle::WillRedirectRequest() {
	return RequestPolicyOrProceed(false);
}

const char *RiNavigationPolicyThrottle::GetNameForLogging() {
	return "RiNavigationPolicyThrottle";
}

void RiNavigationPolicyThrottle::Resolve(ri_navigation_policy_decision decision) {
	request_id_ = 0;
	if (decision == RI_NAV_DECISION_ALLOW) {
		if (tab_)
			tab_->CommitDeferredNavigationStart(navigation_id_, navigation_handle()->GetURL());
		Resume();
	} else {
		CancelDeferredNavigation(CANCEL_AND_IGNORE);
	}
}

void RiNavigationPolicyThrottle::CancelDeferred() {
	request_id_ = 0;
	CancelDeferredNavigation(CANCEL_AND_IGNORE);
}

void RiNavigationPolicyThrottle::CancelRegistration() {
	if (request_id_ != 0) {
		Engine::Get().pending_navigation_policies.erase(request_id_);
		request_id_ = 0;
	}
}

Tab::Tab(ri_handle id, ri_handle profile, std::unique_ptr<content::WebContents> contents)
	: content::WebContentsObserver(contents.get()), id_(id), profile_(profile),
	  contents_(std::move(contents)) {
	Engine::Get().contents_to_tab[contents_.get()] = this;
	tab_interface_ = std::make_unique<SdkTabInterface>(this, contents_.get());
	contents_->SetDelegate(this);
	CreateSessionServiceTabHelper(contents_.get());
	zoom::ZoomController::CreateForWebContents(contents_.get());
	infobars::ContentInfoBarManager::CreateForWebContents(contents_.get());
	if (auto *native_profile = Profile::FromBrowserContext(contents_->GetBrowserContext())) {
		auto &autofill_client_provider =
			autofill::AutofillClientProviderFactory::GetForProfile(native_profile);
		autofill_client_provider.CreateClientForWebContents(contents_.get());
		if (!autofill_client_provider.uses_platform_autofill()) {
			ChromePasswordManagerClient::CreateForWebContents(contents_.get());
		}
	}
	if (!content_settings::PageSpecificContentSettings::GetDelegateForWebContents(
			contents_.get())) {
		content_settings::PageSpecificContentSettings::CreateForWebContents(
			contents_.get(),
			std::make_unique<PageSpecificContentSettingsDelegate>(contents_.get()));
	}
	if (extensions::GetViewType(contents_.get()) == extensions::mojom::ViewType::kInvalid) {
		extensions::SetViewType(contents_.get(), extensions::mojom::ViewType::kTabContents);
	}
	extensions::WebNavigationTabObserver::CreateForWebContents(contents_.get());
	extensions::TabHelper::CreateForWebContents(contents_.get());
	PrefsTabHelper::CreateForWebContents(contents_.get());
	app_tab_helper_ = std::make_unique<extensions::AppTabHelper>(*tab_interface_, contents_.get());
	manage_passwords_ui_controller_ =
		std::make_unique<ManagePasswordsUIController>(*tab_interface_, contents_.get());
	if (!RecentlyAudibleHelper::FromWebContents(contents_.get())) {
		recently_audible_helper_ =
			std::make_unique<RecentlyAudibleHelper>(*tab_interface_, contents_.get());
	}
	if (!HistoryTabHelper::FromWebContents(contents_.get()))
		HistoryTabHelper::CreateForWebContents(contents_.get());
	one_time_permissions_tracker_ =
		std::make_unique<OneTimePermissionsTrackerHelper>(contents_.get());
	if (!permissions::PermissionRequestManager::FromWebContents(contents_.get()))
		permissions::PermissionRequestManager::CreateForWebContents(contents_.get());
	InstallSdkPermissionPromptFactory(contents_.get(), profile_, id_);
	if (auto *zoom_controller = zoom::ZoomController::FromWebContents(contents_.get()))
		zoom_controller->SetShowsNotificationBubble(false);
#if BUILDFLAG(ENABLE_PRINTING)
	printing::InitializePrintingForWebContents(contents_.get());
#endif
	if (!favicon::ContentFaviconDriver::FromWebContents(contents_.get()))
		favicon::CreateContentFaviconDriverForWebContents(contents_.get());
	if (auto *driver = favicon::ContentFaviconDriver::FromWebContents(contents_.get()))
		driver->AddObserver(this);
	last_zoom_factor_ =
		blink::ZoomLevelToZoomFactor(content::HostZoomMap::GetZoomLevel(contents_.get()));
	if (auto *zoom_map = content::HostZoomMap::GetForWebContents(contents_.get())) {
		zoom_subscription_ = zoom_map->AddZoomLevelChangedCallback(
			base::BindRepeating(&Tab::OnZoomLevelChanged, weak_.GetWeakPtr()));
	}
	// Register in the tab list only after all tab helpers (SessionTabHelper,
	// ZoomController, ContentFaviconDriver, RecentlyAudibleHelper, etc.) exist,
	// because TabListInterface observers such as TabsEventRouter inspect them
	// synchronously inside OnTabAdded.
	if (auto *default_host = Engine::Get().EnsureDefaultBrowserHost(profile_)) {
		default_host->tab_list()->AddTab(tab_interface_.get(), /*make_active=*/false);
	}
}

Tab::~Tab() {
	CloseExtensionPopupsForTab(id_);
	if (tab_interface_ && tab_interface_->browser_host()) {
		tab_interface_->browser_host()->tab_list()->RemoveTab(tab_interface_.get(),
															  TabRemovedReason::kDeleted);
	}
	recently_audible_helper_.reset();
	manage_passwords_ui_controller_.reset();
	app_tab_helper_.reset();
	one_time_permissions_tracker_.reset();
	++devtools_generation_;
	devtools_session_.reset();
	pending_crash_cancelled_captures_.clear();
	CancelActiveCapture(/*notify_cancelled=*/false);
	CancelActiveContextMenu();
	CancelPendingPermissions();
	CancelPendingNavigationPolicies();
	Engine::Get().CancelPendingAuthForTab(id_);
	CancelJsDialogsForContents(contents_.get(), /*reset_state=*/true);
	CancelPendingPasswordPromptsForTab(id_);
	CancelPendingAutofillPromptsForTab(id_);
	ResetHangState();
	zoom_subscription_ = {};
	weak_.InvalidateWeakPtrs();
	if (auto *driver = favicon::ContentFaviconDriver::FromWebContents(contents_.get()))
		driver->RemoveObserver(this);
	tab_interface_.reset();
	Engine::Get().contents_to_tab.erase(contents_.get());
	contents_->SetDelegate(nullptr);
	platform::DetachWebContentsView(contents_.get());
	Observe(nullptr);
}

void Tab::PublishCurrentFavicon() {
	auto *driver = favicon::ContentFaviconDriver::FromWebContents(contents_.get());
	auto *entry = contents_->GetController().GetLastCommittedEntry();
	if (driver && driver->FaviconIsValid() && entry)
		PublishFavicon(entry->GetURL(), entry->GetFavicon().url, driver->GetFavicon());
}

void Tab::OnFaviconUpdated(favicon::FaviconDriver *driver, NotificationIconType type,
						   const GURL &url, bool, const gfx::Image &image) {
	if (type != NON_TOUCH_16_DIP || !driver)
		return;
	const GURL active_url = driver->GetActiveURL();
	if (active_url == contents_->GetLastCommittedURL() || active_url == contents_->GetVisibleURL())
		PublishFavicon(active_url, url, image);
}

void Tab::PublishFavicon(const GURL &page_url, const GURL &icon_url, const gfx::Image &image) {
	PendingEvent event{RI_FAVICON_CHANGED, profile_, id_, 0, 0, RI_OK, {}, icon_url.spec()};
	event.document_epoch = document_epoch_;
	event.page_url = page_url.spec();
	event.favicon_png = EncodeFaviconPNG(image);
	Engine::Get().Emit(std::move(event));
}

void Tab::Event(ri_event_type type, int code, std::string text, uint64_t request,
				ri_handle related) {
	Engine::Get().Emit({type, profile_, id_, related, request, code, std::move(text),
						contents_->GetVisibleURL().spec()});
}

void Tab::EmitPopupCreated(ri_handle child_id, const GURL &url, WindowOpenDisposition disposition) {
	PendingEvent event{
		RI_POPUP_CREATED, profile_, id_, child_id, 0, PopupDispositionCode(disposition), {},
		url.spec()};
	event.boolean_flag = (disposition == WindowOpenDisposition::kNewBackgroundTab) ? 1 : 0;
	Engine::Get().Emit(std::move(event));
}

void Tab::ResetHangState() {
	hang_monitor_restarter_.Reset();
	hung_widget_key_.reset();
	hung_widget_is_primary_main_frame_ = false;
	is_unresponsive_ = false;
}

void Tab::ApplyDeferredNavigationStart(const GURL &url) {
	ResetHangState();
	last_theme_color_.reset();
	++document_epoch_;
	last_error_ = 0;
	has_unstopped_started_navigation_ = true;
	PublishFavicon({}, {}, {});
	Engine::Get().Emit({RI_NAVIGATION_STARTED, profile_, id_, 0, 0, 0, {}, url.spec()});
}

void Tab::CommitDeferredNavigationStart(int64_t navigation_id, const GURL &url) {
	if (deferred_start_navigation_ids_.erase(navigation_id) == 0)
		return;
	ApplyDeferredNavigationStart(url);
}

bool Tab::ShouldCheckNavigationPolicy(content::NavigationHandle &navigation) {
	return navigation.IsInPrimaryMainFrame() && !navigation.IsSameDocument() &&
		   !navigation.IsPageActivation() && navigation.IsRendererInitiated() &&
		   navigation.HasUserGesture() && navigation.GetURL().SchemeIsHTTPOrHTTPS() &&
		   ui::PageTransitionCoreTypeIs(navigation.GetPageTransition(), ui::PAGE_TRANSITION_LINK);
}

void Tab::AddNavigationPolicyThrottle(content::NavigationThrottleRegistry &registry) {
	content::NavigationHandle &handle = registry.GetNavigationHandle();
	const int64_t nav_id = handle.GetNavigationId();
	auto throttle = std::make_unique<RiNavigationPolicyThrottle>(
		registry, weak_.GetWeakPtr(), profile_, id_, nav_id, contents_->GetVisibleURL().spec());
	registry.AddThrottle(std::move(throttle));
}

void Tab::DidStartNavigation(content::NavigationHandle *navigation) {
	if (!navigation->IsInPrimaryMainFrame())
		return;
	CancelActiveContextMenu();
	if (ShouldCheckNavigationPolicy(*navigation)) {
		deferred_start_navigation_ids_.insert(navigation->GetNavigationId());
		return;
	}
	if (!navigation->IsSameDocument()) {
		ResetHangState();
		last_theme_color_.reset();
		++document_epoch_;
	}
	last_error_ = 0;
	has_unstopped_started_navigation_ = true;
	if (!navigation->IsSameDocument())
		PublishFavicon({}, {}, {});
	Engine::Get().Emit(
		{RI_NAVIGATION_STARTED, profile_, id_, 0, 0, 0, {}, navigation->GetURL().spec()});
}

void Tab::PublishNavigationState() {
	auto &controller = contents_->GetController();
	const int flags = (controller.CanGoBack() ? RI_NAV_CAN_GO_BACK : 0) |
					  (controller.CanGoForward() ? RI_NAV_CAN_GO_FORWARD : 0) |
					  (contents_->IsLoading() ? RI_NAV_IS_LOADING : 0);
	if (last_nav_state_flags_.has_value() && *last_nav_state_flags_ == flags)
		return;
	last_nav_state_flags_ = flags;
	Event(RI_NAV_STATE_CHANGED, flags);
}

void Tab::NavigationStateChanged(content::WebContents *, content::InvalidateTypes) {
	PublishNavigationState();
}

void Tab::DidStartLoading() {
	PublishNavigationState();
}

void Tab::LoadProgressChanged(double progress) {
	PendingEvent event{RI_LOAD_PROGRESS_CHANGED,		 profile_, id_, 0, 0, 0, {},
					   contents_->GetVisibleURL().spec()};
	event.progress = progress;
	Engine::Get().Emit(std::move(event));
}

void Tab::OnZoomLevelChanged(const content::HostZoomMap::ZoomLevelChange &) {
	PublishZoomIfChanged();
}

void Tab::PublishZoomIfChanged() {
	const double factor =
		blink::ZoomLevelToZoomFactor(content::HostZoomMap::GetZoomLevel(contents_.get()));
	if (!blink::ZoomValuesEqual(factor, last_zoom_factor_)) {
		last_zoom_factor_ = factor;
		PendingEvent event{
			RI_ZOOM_CHANGED, profile_, id_, 0, 0, 0, {}, contents_->GetVisibleURL().spec()};
		event.progress = factor;
		Engine::Get().Emit(std::move(event));
	}
}

void Tab::NavigateMatch(const content::NavigationController::LoadURLParams &params,
						const std::u16string &text, const AutocompleteMatch &match) {
	auto navigation = contents_->GetController().LoadURLWithParams(params);
	if (navigation) {
		accepted_navigation_ = navigation->GetNavigationId();
		accepted_text_ = text;
		accepted_match_ = match;
		// Shortcut learning needs match metadata after the query session can
		// close. None of the enabled providers is a zero-suggest provider.
		accepted_match_->provider = nullptr;
		accepted_match_->duplicate_matches.clear();
	}
}

void Tab::DidFinishNavigation(content::NavigationHandle *navigation) {
	if (!navigation->IsInPrimaryMainFrame())
		return;
	const int64_t nav_id = navigation->GetNavigationId();
	if (deferred_start_navigation_ids_.erase(nav_id) > 0) {
		if (!navigation->HasCommitted()) {
			PendingEvent abort_event{
				RI_NAVIGATION_ABORTED,		profile_, id_, 0, 0, navigation->GetNetErrorCode(), {},
				navigation->GetURL().spec()};
			abort_event.boolean_flag = navigation->IsSameDocument() ? 1 : 0;
			abort_event.navigation = ri_navigation_data{
				sizeof(ri_navigation_data), document_epoch_, navigation->IsSameDocument() ? 1 : 0,
				navigation->IsErrorPage() ? 1 : 0, navigation->GetNetErrorCode()};
			Engine::Get().Emit(std::move(abort_event));
			PublishNavigationState();
			return;
		}
		ApplyDeferredNavigationStart(navigation->GetURL());
	}
	if (accepted_match_ && navigation->GetNavigationId() == accepted_navigation_) {
		if (navigation->HasCommitted() && !navigation->IsErrorPage() &&
			navigation->GetNetErrorCode() == 0) {
			if (auto shortcuts_backend = ShortcutsBackendFactory::GetForProfileIfExists(
					Profile::FromBrowserContext(contents_->GetBrowserContext()))) {
				shortcuts_backend->AddOrUpdateShortcut(accepted_text_, *accepted_match_);
			}
		}
		accepted_match_.reset();
	}
	last_error_ = navigation->GetNetErrorCode();
	if (navigation->HasCommitted()) {
		if (!navigation->IsSameDocument()) {
			CancelPendingPermissions(/*rfh_id=*/std::nullopt, /*emit_cancelled=*/true);
			CancelReloadPagePromptsForTab(id_);
		}
		PendingEvent commit_event{
			RI_NAVIGATION_COMMITTED,	profile_, id_, 0, 0, navigation->GetNetErrorCode(), {},
			navigation->GetURL().spec()};
		commit_event.boolean_flag = navigation->IsSameDocument() ? 1 : 0;
		commit_event.navigation = ri_navigation_data{
			sizeof(ri_navigation_data), document_epoch_, navigation->IsSameDocument() ? 1 : 0,
			navigation->IsErrorPage() ? 1 : 0, navigation->GetNetErrorCode()};
		Engine::Get().Emit(std::move(commit_event));
		PublishThemeColorIfChanged();
	} else {
		PendingEvent abort_event{
			RI_NAVIGATION_ABORTED,		profile_, id_, 0, 0, navigation->GetNetErrorCode(), {},
			navigation->GetURL().spec()};
		abort_event.boolean_flag = navigation->IsSameDocument() ? 1 : 0;
		abort_event.navigation = ri_navigation_data{
			sizeof(ri_navigation_data), document_epoch_, navigation->IsSameDocument() ? 1 : 0,
			navigation->IsErrorPage() ? 1 : 0, navigation->GetNetErrorCode()};
		Engine::Get().Emit(std::move(abort_event));
	}
	PublishNavigationState();
	PublishZoomIfChanged();
	// Run after ContentFaviconDriver observes the navigation. Same-document
	// navigations and restored entries can retain an icon without another update.
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE, base::BindOnce(
					   [](base::WeakPtr<Tab> tab, uint64_t epoch) {
						   if (tab && tab->document_epoch_ == epoch)
							   tab->PublishCurrentFavicon();
					   },
					   weak_.GetWeakPtr(), document_epoch_));
}

void Tab::DidStopLoading() {
	PublishThemeColorIfChanged();
	if (!has_unstopped_started_navigation_) {
		PublishNavigationState();
		return;
	}
	has_unstopped_started_navigation_ = false;
	Event(RI_NAVIGATION_FINISHED, last_error_);
	PublishNavigationState();
}

void Tab::DidChangeThemeColor() {
	PublishThemeColorIfChanged();
}

void Tab::OnBackgroundColorChanged() {
	PublishThemeColorIfChanged();
}

ri_theme_color Tab::GetThemeColor() const {
	ri_theme_color result{};
	result.struct_size = sizeof(result);
	if (const std::optional<SkColor> theme = contents_->GetThemeColor(); theme.has_value()) {
		result.has_theme_color = 1;
		result.theme_r = static_cast<uint8_t>(SkColorGetR(*theme));
		result.theme_g = static_cast<uint8_t>(SkColorGetG(*theme));
		result.theme_b = static_cast<uint8_t>(SkColorGetB(*theme));
		result.theme_a = static_cast<uint8_t>(SkColorGetA(*theme));
	}
	std::optional<SkColor> bg = contents_->GetBackgroundColor();
	if (!bg.has_value() || SkColorGetA(*bg) == 0) {
		if (auto *view = contents_->GetRenderWidgetHostView()) {
			if (const std::optional<SkColor> view_bg = view->GetBackgroundColor();
				view_bg.has_value() && SkColorGetA(*view_bg) > 0) {
				bg = view_bg;
			}
		}
	}
	if (bg.has_value() && SkColorGetA(*bg) > 0) {
		result.has_background_color = 1;
		result.background_r = static_cast<uint8_t>(SkColorGetR(*bg));
		result.background_g = static_cast<uint8_t>(SkColorGetG(*bg));
		result.background_b = static_cast<uint8_t>(SkColorGetB(*bg));
		result.background_a = static_cast<uint8_t>(SkColorGetA(*bg));
	}
	if (result.has_theme_color && result.theme_a > 0) {
		result.has_color = 1;
		result.r = result.theme_r;
		result.g = result.theme_g;
		result.b = result.theme_b;
		result.a = result.theme_a;
	} else if (result.has_background_color && result.background_a > 0) {
		result.has_color = 1;
		result.r = result.background_r;
		result.g = result.background_g;
		result.b = result.background_b;
		result.a = result.background_a;
	}
	return result;
}

void Tab::PublishThemeColorIfChanged() {
	const ri_theme_color current = GetThemeColor();
	if (last_theme_color_.has_value() && ThemeColorsEqual(*last_theme_color_, current))
		return;
	last_theme_color_ = current;
	PendingEvent event{RI_THEME_COLOR_CHANGED,			 profile_, id_, 0, 0, RI_OK, {},
					   contents_->GetVisibleURL().spec()};
	event.document_epoch = document_epoch_;
	event.theme_color = current;
	Engine::Get().Emit(std::move(event));
}

void Tab::TitleWasSet(content::NavigationEntry *) {
	Event(RI_TITLE_CHANGED, 0, base::UTF16ToUTF8(contents_->GetTitle()));
}

void Tab::OnAudioStateChanged(bool audible) {
	PendingEvent event{RI_AUDIO_STATE_CHANGED,			 profile_, id_, 0, 0, 0, {},
					   contents_->GetVisibleURL().spec()};
	event.boolean_flag = audible ? 1 : 0;
	Engine::Get().Emit(std::move(event));
}

void Tab::PrimaryMainFrameRenderProcessGone(base::TerminationStatus status) {
	ri_renderer_exit_reason reason = RI_RENDERER_EXIT_UNKNOWN;
	switch (status) {
	case base::TERMINATION_STATUS_NORMAL_TERMINATION:
		reason = RI_RENDERER_EXIT_NORMAL;
		break;
	case base::TERMINATION_STATUS_ABNORMAL_TERMINATION:
		reason = RI_RENDERER_EXIT_ABNORMAL;
		break;
	case base::TERMINATION_STATUS_PROCESS_CRASHED:
		reason = RI_RENDERER_EXIT_CRASHED;
		break;
	case base::TERMINATION_STATUS_PROCESS_WAS_KILLED:
		reason = RI_RENDERER_EXIT_KILLED;
		break;
	case base::TERMINATION_STATUS_OOM:
	case base::TERMINATION_STATUS_EVICTED_FOR_MEMORY:
		reason = RI_RENDERER_EXIT_OUT_OF_MEMORY;
		break;
	case base::TERMINATION_STATUS_LAUNCH_FAILED:
		reason = RI_RENDERER_EXIT_LAUNCH_FAILED;
		break;
	default:
		break;
	}
	CancelActiveCapture(/*notify_cancelled=*/true);
	CancelActiveContextMenu();
	CancelPendingPermissions(/*rfh_id=*/std::nullopt, /*emit_cancelled=*/true);
	CancelPendingNavigationPolicies();
	ResetHangState();
	if (is_fullscreen_) {
		is_fullscreen_ = false;
		PendingEvent fs_event{
			RI_FULLSCREEN_CHANGED, profile_, id_, 0, 0, 0, {}, contents_->GetVisibleURL().spec()};
		fs_event.boolean_flag = 0;
		Engine::Get().Emit(std::move(fs_event));
	}
	Event(RI_RENDERER_TERMINATED, reason);
}

void Tab::RendererUnresponsive(content::WebContents *source,
							   content::RenderWidgetHost *render_widget_host,
							   base::RepeatingClosure hang_monitor_restarter) {
	if (source != contents_.get())
		return;
	std::optional<HungWidgetKey> key;
	if (render_widget_host && render_widget_host->GetProcess()) {
		key = HungWidgetKey{render_widget_host->GetProcess()->GetDeprecatedID(),
							render_widget_host->GetRoutingID()};
	}
	auto *main_rfh = contents_->GetPrimaryMainFrame();
	const bool is_primary_main =
		main_rfh && render_widget_host && main_rfh->GetRenderWidgetHost() == render_widget_host;
	if (is_unresponsive_ && hung_widget_is_primary_main_frame_ && !is_primary_main)
		return;
	hang_monitor_restarter_ = std::move(hang_monitor_restarter);
	hung_widget_key_ = key;
	hung_widget_is_primary_main_frame_ = is_primary_main;
	if (!is_unresponsive_) {
		is_unresponsive_ = true;
		Event(RI_RENDERER_UNRESPONSIVE);
	}
}

void Tab::RendererResponsive(content::WebContents *source,
							 content::RenderWidgetHost *render_widget_host) {
	if (source != contents_.get() || !is_unresponsive_)
		return;
	if (hung_widget_key_.has_value() && render_widget_host && render_widget_host->GetProcess()) {
		const HungWidgetKey key{render_widget_host->GetProcess()->GetDeprecatedID(),
								render_widget_host->GetRoutingID()};
		if (key != *hung_widget_key_)
			return;
	}
	ResetHangState();
	Event(RI_RENDERER_RESPONSIVE);
}

ri_status Tab::WaitForRenderer() {
	auto restarter = std::move(hang_monitor_restarter_);
	ResetHangState();
	if (restarter) {
		restarter.Run();
	}
	return RI_OK;
}

void Tab::RunFileChooser(content::RenderFrameHost *render_frame_host,
						 scoped_refptr<content::FileSelectListener> listener,
						 const blink::mojom::FileChooserParams &params) {
	FileSelectHelper::RunFileChooser(render_frame_host, std::move(listener), params);
}

void Tab::EnumerateDirectory(content::WebContents *web_contents,
							 scoped_refptr<content::FileSelectListener> listener,
							 const base::FilePath &path) {
	FileSelectHelper::EnumerateDirectory(web_contents, std::move(listener), path);
}

void Tab::EnterFullscreenModeForTab(content::RenderFrameHost *requesting_frame,
									const blink::mojom::FullscreenOptions &) {
	if (!requesting_frame ||
		content::WebContents::FromRenderFrameHost(requesting_frame) != contents_.get())
		return;
	if (!is_fullscreen_) {
		is_fullscreen_ = true;
		PendingEvent event{
			RI_FULLSCREEN_CHANGED, profile_, id_, 0, 0, 0, {}, contents_->GetVisibleURL().spec()};
		event.boolean_flag = 1;
		Engine::Get().Emit(std::move(event));
	}
	if (auto *rwh = contents_->GetPrimaryMainFrame()->GetRenderWidgetHost())
		rwh->SynchronizeVisualProperties();
}

void Tab::ExitFullscreenModeForTab(content::WebContents *web_contents) {
	if (web_contents != contents_.get())
		return;
	if (is_fullscreen_) {
		is_fullscreen_ = false;
		PendingEvent event{
			RI_FULLSCREEN_CHANGED, profile_, id_, 0, 0, 0, {}, contents_->GetVisibleURL().spec()};
		event.boolean_flag = 0;
		Engine::Get().Emit(std::move(event));
	}
	if (auto *rwh = contents_->GetPrimaryMainFrame()->GetRenderWidgetHost())
		rwh->SynchronizeVisualProperties();
}

bool Tab::IsFullscreenForTabOrPending(const content::WebContents *web_contents) {
	return web_contents == contents_.get() && is_fullscreen_;
}

void Tab::MediaPictureInPictureChanged(bool is_picture_in_picture) {
	PendingEvent event{
		RI_PIP_STATE_CHANGED, profile_, id_, 0, 0, RI_OK, {}, contents_->GetVisibleURL().spec()};
	event.boolean_flag = is_picture_in_picture ? 1 : 0;
	Engine::Get().Emit(std::move(event));
}

void Tab::RenderFrameDeleted(content::RenderFrameHost *render_frame_host) {
	if (active_context_menu_ && active_context_menu_->rfh_id == render_frame_host->GetGlobalId()) {
		CancelActiveContextMenu();
	}
	CancelPendingPermissions(render_frame_host->GetGlobalId(), /*emit_cancelled=*/true);
	if (is_unresponsive_ && !hung_widget_is_primary_main_frame_ && hung_widget_key_.has_value()) {
		if (auto *rwh = render_frame_host->GetRenderWidgetHost(); rwh && rwh->GetProcess()) {
			const HungWidgetKey key{rwh->GetProcess()->GetDeprecatedID(), rwh->GetRoutingID()};
			if (key == *hung_widget_key_) {
				ResetHangState();
				Event(RI_RENDERER_RESPONSIVE);
			}
		}
	}
}

void Tab::FindInPage(const char *query, bool forward, bool match_case, bool find_next) {
	if (query[0] == '\0') {
		contents_->StopFinding(content::STOP_FIND_ACTION_CLEAR_SELECTION);
		return;
	}
	auto options = blink::mojom::FindOptions::New();
	options->forward = forward;
	options->match_case = match_case;
	options->new_session = !find_next;
	options->find_match = true;
	contents_->Find(base::UTF8ToUTF16(query), std::move(options), false,
					[this](int request_id) { next_find_request_id_ = request_id; });
}

void Tab::DidReceiveFindReply(int request_id, int number_of_matches, const gfx::Rect &,
							  int active_match_ordinal, bool final_update) {
	PendingEvent event{RI_FIND_RESULT,
					   profile_,
					   id_,
					   0,
					   static_cast<uint64_t>(request_id),
					   0,
					   {},
					   contents_->GetVisibleURL().spec()};
	event.find_result = ri_find_data{static_cast<uint64_t>(request_id), number_of_matches,
									 active_match_ordinal, final_update ? 1 : 0};
	Engine::Get().Emit(std::move(event));
}

void Tab::CancelPendingNavigationPolicies() {
	Engine::Get().CancelAllThrottlesForTab(id_);
}

void Tab::CloseContents(content::WebContents *) {
	Event(RI_CLOSE_REQUESTED);
}

content::WebContents *
Tab::OpenURLFromTab(content::WebContents *source, const content::OpenURLParams &params,
					base::OnceCallback<void(content::NavigationHandle &)> callback) {
	if (source && source != contents_.get())
		return nullptr;
	switch (params.disposition) {
	case WindowOpenDisposition::kCurrentTab: {
		auto weak = weak_.GetWeakPtr();
		auto handle = contents_->GetController().LoadURLWithParams(
			content::NavigationController::LoadURLParams(params));
		if (handle && callback)
			std::move(callback).Run(*handle);
		return weak && handle ? weak->contents_.get() : nullptr;
	}
	case WindowOpenDisposition::kNewBackgroundTab:
	case WindowOpenDisposition::kNewForegroundTab:
	case WindowOpenDisposition::kNewPopup:
	case WindowOpenDisposition::kNewWindow: {
		const ri_handle new_id =
			OpenNewTab(content::NavigationController::LoadURLParams(params),
					   params.source_site_instance.get(), std::move(callback), params.disposition);
		if (!new_id)
			return nullptr;
		auto &tabs = Engine::Get().tabs;
		auto it = tabs.find(new_id);
		return it == tabs.end() ? nullptr : it->second->contents();
	}
	default:
		return nullptr;
	}
}

content::WebContents *Tab::AddNewContents(content::WebContents *,
										  std::unique_ptr<content::WebContents> contents,
										  const GURL &target_url, WindowOpenDisposition disposition,
										  const blink::mojom::WindowFeatures &, bool,
										  bool *blocked) {
	auto &engine = Engine::Get();
	const auto id = engine.Next();
	auto child = std::make_unique<Tab>(id, profile_, std::move(contents));
	auto *child_tab = child.get();
	auto *result = child->contents();
	engine.tabs.emplace(id, std::move(child));
	if (blocked)
		*blocked = false;
	const GURL &popup_url = target_url.is_empty() ? result->GetVisibleURL() : target_url;
	EmitPopupCreated(id, popup_url, disposition);
	child_tab->PublishNavigationState();
	child_tab->PublishCurrentFavicon();
	return result; // Preserve Chromium's original popup/opener/partition
				   // objects.
}

void Tab::Evaluate(uint64_t request, const char *script) {
	struct ScriptEvalState {
		base::WeakPtr<Tab> tab;
		uint64_t epoch = 0;
		uint64_t request = 0;
		bool completed = false;
		ScriptEvalState(base::WeakPtr<Tab> t, uint64_t e, uint64_t r)
			: tab(std::move(t)), epoch(e), request(r) {}
		ScriptEvalState(const ScriptEvalState &) = delete;
		ScriptEvalState &operator=(const ScriptEvalState &) = delete;
		~ScriptEvalState() {
			if (!completed && tab)
				tab->Event(RI_SCRIPT_RESULT, RI_CANCELLED, {}, request);
		}
	};
	auto state = std::make_unique<ScriptEvalState>(weak_.GetWeakPtr(), document_epoch_, request);
	// An embedder-owned isolated world, not the page's main world. This uses
	// Chromium's production API; no ExecuteJavaScriptForTests escape hatch.
	contents_->GetPrimaryMainFrame()->ExecuteJavaScriptInIsolatedWorld(
		base::UTF8ToUTF16(script),
		base::BindOnce(
			[](std::unique_ptr<ScriptEvalState> state, base::Value result) {
				state->completed = true;
				if (!state->tab)
					return;
				if (state->tab->document_epoch_ != state->epoch) {
					state->tab->Event(RI_SCRIPT_RESULT, RI_CANCELLED, {}, state->request);
					return;
				}
				std::string json;
				base::JSONWriter::Write(result, &json);
				state->tab->Event(RI_SCRIPT_RESULT, RI_OK, std::move(json), state->request);
			},
			std::move(state)),
		content::ISOLATED_WORLD_ID_CONTENT_END);
}

content::KeyboardEventProcessingResult
Tab::PreHandleKeyboardEvent(content::WebContents *, const input::NativeWebKeyboardEvent &) {
	return content::KeyboardEventProcessingResult::NOT_HANDLED;
}

bool Tab::HandleKeyboardEvent(content::WebContents *, const input::NativeWebKeyboardEvent &event) {
	if (ForwardKeyboardEventToDevTools(event))
		return true;
	return platform::HandleUnhandledKeyboardEvent(contents_.get(), event);
}

ri_handle Tab::OpenNewTab(const content::NavigationController::LoadURLParams &navigation,
						  content::SiteInstance *site_instance,
						  base::OnceCallback<void(content::NavigationHandle &)> callback,
						  std::optional<WindowOpenDisposition> popup_disposition) {
	auto &e = Engine::Get();
	auto profile_it = e.profiles.find(profile_);
	if (profile_it == e.profiles.end() || !profile_it->second.profile)
		return 0;
	const auto new_id = e.Next();
	content::WebContents::CreateParams create_params(profile_it->second.profile, site_instance);
	create_params.initially_hidden = true;
	auto new_contents = content::WebContents::Create(create_params);
	auto child = std::make_unique<Tab>(new_id, profile_, std::move(new_contents));
	auto *child_tab = child.get();
	e.tabs.emplace(new_id, std::move(child));
	if (popup_disposition)
		EmitPopupCreated(new_id, navigation.url, *popup_disposition);
	auto handle = child_tab->contents()->GetController().LoadURLWithParams(navigation);
	if (handle && callback)
		std::move(callback).Run(*handle);
	return new_id;
}

Tab *AdoptExternalTab(ri_handle profile_id, std::unique_ptr<content::WebContents> contents,
					  const GURL &url, WindowOpenDisposition disposition, ri_handle opener_tab,
					  SdkBrowserHost *target_host) {
	auto &e = Engine::Get();
	auto prof_it = e.profiles.find(profile_id);
	if (prof_it == e.profiles.end() || !prof_it->second.profile)
		return nullptr;
	if (!contents) {
		content::WebContents::CreateParams create_params(prof_it->second.profile);
		create_params.initially_hidden = true;
		contents = content::WebContents::Create(create_params);
	}
	const ri_handle new_id = e.Next();
	auto tab = std::make_unique<Tab>(new_id, profile_id, std::move(contents));
	Tab *raw = tab.get();
	e.tabs.emplace(new_id, std::move(tab));
	SdkBrowserHost *host = target_host ? target_host : e.FindActiveOrDefaultBrowserHost(profile_id);
	if (host) {
		const bool foreground = disposition != WindowOpenDisposition::kNewBackgroundTab;
		if (raw->tab_interface()->browser_host() != host || foreground) {
			host->tab_list()->AddTab(raw->tab_interface(), foreground);
		}
	}
	PendingEvent event{RI_POPUP_CREATED,
					   profile_id,
					   opener_tab,
					   new_id,
					   0,
					   PopupDispositionCode(disposition),
					   {},
					   url.is_valid() ? url.spec() : ""};
	event.boolean_flag = (disposition == WindowOpenDisposition::kNewBackgroundTab) ? 1 : 0;
	e.Emit(std::move(event));
	return raw;
}

ri_status ExecuteEditCommandOnContents(content::WebContents *contents, const char *command,
									   bool allow_print) {
	if (!command)
		return RI_INVALID_ARGUMENT;
	if (!contents)
		return RI_NOT_READY;
	auto *frame = contents->GetPrimaryMainFrame();
	if (!frame || !frame->IsRenderFrameLive())
		return RI_NOT_READY;
	std::string_view cmd(command);
	if (cmd == "Undo") {
		contents->Undo();
	} else if (cmd == "Redo") {
		contents->Redo();
	} else if (cmd == "Cut") {
		contents->Cut();
	} else if (cmd == "Copy") {
		contents->Copy();
	} else if (cmd == "Paste") {
		contents->Paste();
	} else if (cmd == "PasteAndMatchStyle") {
		contents->PasteAndMatchStyle();
	} else if (cmd == "Delete") {
		contents->Delete();
	} else if (cmd == "SelectAll") {
		contents->SelectAll();
	} else if (cmd == "Unselect") {
		contents->CollapseSelection();
	} else if (allow_print && cmd == "Print") {
#if BUILDFLAG(ENABLE_PRINTING)
		printing::StartPrint(contents, /*print_preview_disabled=*/true, false);
#else
		return RI_UNSUPPORTED;
#endif
	} else {
		return RI_INVALID_ARGUMENT;
	}
	return RI_OK;
}

ri_status Tab::ExecuteEditCommand(const char *command) {
	return ExecuteEditCommandOnContents(contents_.get(), command, /*allow_print=*/true);
}

ri_status Tab::CapturePage(uint64_t request_id, const ri_capture_options &options,
						   ri_capture_callback callback, void *context) {
	if (active_capture_)
		return RI_BUSY;
	auto *frame = contents_->GetPrimaryMainFrame();
	if (!frame || !frame->IsRenderFrameLive() || !contents_->GetRenderWidgetHostView())
		return RI_NOT_READY;
	const uint64_t generation = ++capture_generation_;
	auto capturer = contents_->IncrementCapturerCount(gfx::Size(), /*stay_hidden=*/false,
													  /*stay_awake=*/true, /*is_activity=*/false);
	active_capture_ =
		std::make_unique<TabCaptureOperation>(weak_.GetWeakPtr(), generation, request_id, options,
											  callback, context, std::move(capturer));
	active_capture_->Start(contents_.get());
	return RI_OK;
}

void Tab::FinishCaptureOperation(uint64_t generation, uint64_t request_id, ri_status status,
								 std::vector<uint8_t> png, int32_t pixel_width,
								 int32_t pixel_height) {
	if (!active_capture_ || active_capture_->generation() != generation)
		return;
	auto op = std::move(active_capture_);
	auto callback = op->callback();
	void *context = op->context();
	op.reset();
	ri_capture_result result{};
	result.struct_size = sizeof(result);
	result.tab = id_;
	result.request_id = request_id;
	result.status = status;
	result.png = png.empty() ? nullptr : png.data();
	result.png_size = png.size();
	result.pixel_width = pixel_width;
	result.pixel_height = pixel_height;
	if (callback)
		callback(context, &result);
}

void Tab::CancelActiveCapture(bool notify_cancelled) {
	++capture_generation_;
	if (!active_capture_)
		return;
	auto op = std::move(active_capture_);
	if (!notify_cancelled) {
		op.reset();
		return;
	}
	const uint64_t request_id = op->request_id();
	const ri_capture_callback callback = op->callback();
	void *context = op->context();
	op.reset();
	if (!callback)
		return;
	pending_crash_cancelled_captures_.insert(request_id);
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE,
		base::BindOnce(
			[](base::WeakPtr<Tab> tab, ri_handle tab_id, uint64_t request_id,
			   ri_capture_callback callback, void *context) {
				if (!tab || tab->pending_crash_cancelled_captures_.erase(request_id) == 0)
					return;
				ri_capture_result result{};
				result.struct_size = sizeof(result);
				result.tab = tab_id;
				result.request_id = request_id;
				result.status = RI_CANCELLED;
				callback(context, &result);
			},
			weak_.GetWeakPtr(), id_, request_id, callback, context));
}

ri_status Tab::CancelCapture(uint64_t request_id) {
	if (request_id == 0) {
		pending_crash_cancelled_captures_.clear();
	} else {
		pending_crash_cancelled_captures_.erase(request_id);
	}
	if (active_capture_ && (request_id == 0 || active_capture_->request_id() == request_id)) {
		CancelActiveCapture(/*notify_cancelled=*/false);
	}
	return RI_OK;
}

ri_status CreateTab(ri_handle profile, const char *url, ri_handle *out) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!url || !out || !GURL(url).is_valid())
		return RI_INVALID_ARGUMENT;
	auto &e = Engine::Get();
	auto it = e.profiles.find(profile);
	if (it == e.profiles.end())
		return RI_INVALID_HANDLE;
	if (!it->second.profile)
		return RI_NOT_READY;
	const ri_handle id = e.Next();
	content::WebContents::CreateParams params(it->second.profile);
	params.initially_hidden = true;
	auto contents = content::WebContents::Create(params);
	auto tab = std::make_unique<Tab>(id, profile, std::move(contents));
	auto *raw = tab.get();
	e.tabs.emplace(id, std::move(tab));
	*out = id;
	raw->contents()->GetController().LoadURL(GURL(url), content::Referrer(),
											 ui::PAGE_TRANSITION_TYPED, {});
	return RI_OK;
}

ri_status CloseTab(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	return Engine::Get().tabs.erase(id) ? RI_OK : RI_INVALID_HANDLE;
}

namespace {

void SyncDefaultHostActivation(Tab *tab, bool visible) {
	auto *iface = tab ? tab->tab_interface() : nullptr;
	if (!iface)
		return;
	iface->SetVisible(visible);
	auto *host = iface->browser_host();
	if (!visible || !host || host->window_handle() != 0)
		return;
	auto *active = static_cast<SdkTabInterface *>(host->tab_list()->GetActiveTab());
	if (!active || active == iface || !active->IsVisible()) {
		host->tab_list()->AddTab(iface, /*make_active=*/true);
	}
}

} // namespace

ri_status Attach(ri_handle id, void *parent) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!parent)
		tab->CancelActiveContextMenu();
	platform::AttachWebContentsView(tab->contents(), parent);
	SyncDefaultHostActivation(tab, parent != nullptr);
	tab->SyncDevToolsToolboxAttachment();
	return RI_OK;
}

ri_status Detach(ri_handle tab) {
	return Attach(tab, nullptr);
}

ri_status Visible(ri_handle id, int visible) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!visible)
		tab->CancelActiveContextMenu();
	platform::SetWebContentsViewVisible(tab->contents(), visible != 0);
	SyncDefaultHostActivation(tab, visible != 0);
	tab->SyncDevToolsToolboxAttachment();
	tab->SyncDevToolsToolboxVisibility(visible != 0);
	return RI_OK;
}

ri_status Focus(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (auto *iface = tab->tab_interface()) {
		if (auto *host = iface->browser_host(); host && host->window_handle() == 0)
			host->tab_list()->AddTab(iface, /*make_active=*/true);
	}
	tab->contents()->Focus();
	return RI_OK;
}

ri_status TabResignFocus(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	platform::ResignFocusWebContentsView(tab->contents());
	return RI_OK;
}

ri_status Navigate(ri_handle id, const char *url) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!url || !GURL(url).is_valid())
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->GetController().LoadURL(GURL(url), content::Referrer(),
											 ui::PAGE_TRANSITION_TYPED, {});
	return RI_OK;
}

ri_status Back(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetController().CanGoBack())
		return RI_NOT_READY;
	tab->contents()->GetController().GoBack();
	return RI_OK;
}

ri_status Forward(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetController().CanGoForward())
		return RI_NOT_READY;
	tab->contents()->GetController().GoForward();
	return RI_OK;
}

ri_status ReloadV2(ri_handle id, int ignore_cache) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (tab->ReloadViaDevTools(ignore_cache != 0))
		return RI_OK;
	tab->contents()->GetController().Reload(
		ignore_cache ? content::ReloadType::BYPASSING_CACHE : content::ReloadType::NORMAL, false);
	return RI_OK;
}

ri_status TabStop(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->Stop();
	return RI_OK;
}

ri_status TabSetMuted(ri_handle id, int muted) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->SetAudioMuted(muted != 0);
	return RI_OK;
}

ri_status TabIsMuted(ri_handle id, int *muted) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!muted)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*muted = tab->contents()->IsAudioMuted() ? 1 : 0;
	return RI_OK;
}

ri_status TabRespondNavigationPolicy(uint64_t request_id, ri_navigation_policy_decision decision) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (decision != RI_NAV_DECISION_ALLOW && decision != RI_NAV_DECISION_CANCEL &&
		decision != RI_NAV_DECISION_OPEN_IN_NEW_TAB && decision != RI_NAV_DECISION_OPEN_IN_PEEK)
		return RI_INVALID_ARGUMENT;
	auto &pending = Engine::Get().pending_navigation_policies;
	auto it = pending.find(request_id);
	if (it == pending.end())
		return RI_INVALID_HANDLE;
	base::WeakPtr<RiNavigationPolicyThrottle> throttle = it->second;
	pending.erase(it);
	if (!throttle)
		return RI_INVALID_HANDLE;
	throttle->Resolve(decision);
	return RI_OK;
}

ri_status TabFind(ri_handle id, const char *query, int forward, int match_case, int find_next) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!query || !base::IsStringUTF8(query))
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->FindInPage(query, forward != 0, match_case != 0, find_next != 0);
	return RI_OK;
}

ri_status TabStopFind(ri_handle id, int clear_selection) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->StopFinding(clear_selection ? content::STOP_FIND_ACTION_CLEAR_SELECTION
												 : content::STOP_FIND_ACTION_KEEP_SELECTION);
	return RI_OK;
}

ri_status TabExecuteEditCommand(ri_handle tab_id, const char *command) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(tab_id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->ExecuteEditCommand(command);
}

ri_status TabSetZoom(ri_handle id, double factor) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!std::isfinite(factor) || factor <= 0.0)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	const double clamped =
		std::clamp(factor, blink::kMinimumBrowserZoomFactor, blink::kMaximumBrowserZoomFactor);
	content::HostZoomMap::SetZoomLevel(tab->contents(), blink::ZoomFactorToZoomLevel(clamped));
	tab->PublishZoomIfChanged();
	return RI_OK;
}

ri_status TabGetZoom(ri_handle id, double *factor) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!factor)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*factor = blink::ZoomLevelToZoomFactor(content::HostZoomMap::GetZoomLevel(tab->contents()));
	return RI_OK;
}

ri_status TabCapturePage(ri_handle id, uint64_t request_id, const ri_capture_options *options,
						 ri_capture_callback callback, void *context) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	constexpr size_t kMinCaptureOptionsSize = offsetof(ri_capture_options, device_scale_factor) +
											  sizeof(ri_capture_options::device_scale_factor);
	if (!options || options->struct_size < kMinCaptureOptionsSize || !callback)
		return RI_INVALID_ARGUMENT;
	ri_capture_options normalized{};
	normalized.struct_size = sizeof(normalized);
	normalized.mode = options->mode;
	normalized.clip_x = options->clip_x;
	normalized.clip_y = options->clip_y;
	normalized.clip_width = options->clip_width;
	normalized.clip_height = options->clip_height;
	normalized.portrait_width = options->portrait_width;
	normalized.portrait_height = options->portrait_height;
	normalized.device_scale_factor = options->device_scale_factor;
	constexpr size_t kResizeCaptureOptionsSize = offsetof(ri_capture_options, target_pixel_height) +
												 sizeof(ri_capture_options::target_pixel_height);
	if (options->struct_size >= kResizeCaptureOptionsSize) {
		normalized.target_pixel_width = options->target_pixel_width;
		normalized.target_pixel_height = options->target_pixel_height;
	}
	const bool any_target_size =
		normalized.target_pixel_width != 0 || normalized.target_pixel_height != 0;
	switch (normalized.mode) {
	case RI_CAPTURE_VIEWPORT: {
		if (!std::isfinite(normalized.clip_x) || !std::isfinite(normalized.clip_y) ||
			!std::isfinite(normalized.clip_width) || !std::isfinite(normalized.clip_height))
			return RI_INVALID_ARGUMENT;
		const bool any_clip_size = normalized.clip_width != 0.0 || normalized.clip_height != 0.0;
		if (any_clip_size && (normalized.clip_width <= 0.0 || normalized.clip_height <= 0.0 ||
							  normalized.clip_x < 0.0 || normalized.clip_y < 0.0))
			return RI_INVALID_ARGUMENT;
		if (any_target_size &&
			(normalized.target_pixel_width <= 0 || normalized.target_pixel_height <= 0 ||
			 normalized.target_pixel_width > 8192 || normalized.target_pixel_height > 8192))
			return RI_INVALID_ARGUMENT;
		break;
	}
	case RI_CAPTURE_FULL_PAGE:
		if (any_target_size)
			return RI_INVALID_ARGUMENT;
		break;
	case RI_CAPTURE_PORTRAIT:
		if (any_target_size)
			return RI_INVALID_ARGUMENT;
		if (normalized.portrait_width < 0 || normalized.portrait_height < 0 ||
			normalized.portrait_width > 8192 || normalized.portrait_height > 8192)
			return RI_INVALID_ARGUMENT;
		if (!std::isfinite(normalized.device_scale_factor) ||
			normalized.device_scale_factor < 0.0 || normalized.device_scale_factor > 8.0)
			return RI_INVALID_ARGUMENT;
		break;
	default:
		return RI_INVALID_ARGUMENT;
	}
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->CapturePage(request_id, normalized, callback, context);
}

ri_status TabCancelCapture(ri_handle id, uint64_t request_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->CancelCapture(request_id);
}

ri_status TabExitFullscreen(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	tab->contents()->ExitFullscreen(/*will_cause_resize=*/false);
	return RI_OK;
}

ri_status TabIsPictureInPicture(ri_handle id, int32_t *out_is_pip) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!out_is_pip)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*out_is_pip = (tab->contents()->HasPictureInPictureVideo() ||
				   tab->contents()->HasPictureInPictureDocument())
					  ? 1
					  : 0;
	return RI_OK;
}

ri_status TabExitPictureInPicture(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (auto *pip_manager = PictureInPictureWindowManager::GetInstance()) {
		if (pip_manager->GetWebContents() == tab->contents() ||
			pip_manager->GetChildWebContents() == tab->contents()) {
			pip_manager->ExitPictureInPicture();
		}
	}
	return RI_OK;
}

ri_status TabSavePage(ri_handle id, const char *main_file_path, const char *resources_dir,
					  ri_save_page_type save_type) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!main_file_path || main_file_path[0] == '\0' || !base::IsStringUTF8(main_file_path))
		return RI_INVALID_ARGUMENT;
	content::SavePageType mapped_type = content::SAVE_PAGE_TYPE_UNKNOWN;
	switch (save_type) {
	case RI_SAVE_PAGE_HTML_ONLY:
		mapped_type = content::SAVE_PAGE_TYPE_AS_ONLY_HTML;
		break;
	case RI_SAVE_PAGE_COMPLETE_HTML:
		mapped_type = content::SAVE_PAGE_TYPE_AS_COMPLETE_HTML;
		break;
	case RI_SAVE_PAGE_MHTML:
		mapped_type = content::SAVE_PAGE_TYPE_AS_MHTML;
		break;
	default:
		return RI_INVALID_ARGUMENT;
	}
	const base::FilePath main_file = base::FilePath::FromUTF8Unsafe(main_file_path);
	if (!main_file.IsAbsolute())
		return RI_INVALID_ARGUMENT;
	base::FilePath dir_path;
	if (resources_dir && resources_dir[0] != '\0') {
		if (!base::IsStringUTF8(resources_dir))
			return RI_INVALID_ARGUMENT;
		dir_path = base::FilePath::FromUTF8Unsafe(resources_dir);
		if (!dir_path.IsAbsolute())
			return RI_INVALID_ARGUMENT;
	} else if (mapped_type == content::SAVE_PAGE_TYPE_AS_COMPLETE_HTML) {
		dir_path = base::FilePath(main_file.RemoveExtension().value() + "_files");
	}
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->IsSavable())
		return RI_UNSUPPORTED;
	return tab->contents()->SavePage(main_file, dir_path, mapped_type) ? RI_OK : RI_FAILED;
}

ri_status TabGetThemeColor(ri_handle id, ri_theme_color *out_color) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!out_color || out_color->struct_size < sizeof(ri_theme_color))
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*out_color = tab->GetThemeColor();
	return RI_OK;
}

ri_status TabGetSecurityInfo(ri_handle id, ri_security_info_callback callback, void *context) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!callback)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;

	ri_security_info info{};
	info.struct_size = sizeof(info);
	info.state = RI_SECURITY_STATE_LOCAL;
	std::string subject_name;
	std::string issuer_name;
	std::vector<ri_der_certificate> certificates;

	auto *entry = tab->contents()->GetController().GetVisibleEntry();
	if (entry && !entry->IsInitialEntry()) {
		const GURL &url = entry->GetURL();
		const content::SSLStatus &ssl = entry->GetSSL();
		auto visible_state = security_state::GetVisibleSecurityState(tab->contents());
		const security_state::SecurityLevel level =
			visible_state ? security_state::GetSecurityLevel(*visible_state) : security_state::NONE;

		const bool has_mixed =
			(ssl.content_status & (content::SSLStatus::DISPLAYED_INSECURE_CONTENT |
								   content::SSLStatus::RAN_INSECURE_CONTENT |
								   content::SSLStatus::DISPLAYED_CONTENT_WITH_CERT_ERRORS |
								   content::SSLStatus::RAN_CONTENT_WITH_CERT_ERRORS |
								   content::SSLStatus::DISPLAYED_FORM_WITH_INSECURE_ACTION)) != 0;
		const bool has_cert_error = ssl.initialized && net::IsCertStatusError(ssl.cert_status);
		info.has_cert_error = has_cert_error ? 1 : 0;
		info.has_mixed_content = has_mixed ? 1 : 0;
		info.cert_status = ssl.initialized ? static_cast<uint32_t>(ssl.cert_status) : 0u;

		if (ssl.certificate) {
			subject_name = ssl.certificate->subject().GetDisplayName();
			issuer_name = ssl.certificate->issuer().GetDisplayName();
			if (!ssl.certificate->valid_start().is_null())
				info.valid_start_us =
					(ssl.certificate->valid_start() - base::Time::UnixEpoch()).InMicroseconds();
			if (!ssl.certificate->valid_expiry().is_null())
				info.valid_expiry_us =
					(ssl.certificate->valid_expiry() - base::Time::UnixEpoch()).InMicroseconds();
			const auto &buffers = ssl.certificate->cert_buffers();
			certificates.reserve(buffers.size());
			for (const auto &buf : buffers) {
				auto span = net::x509_util::CryptoBufferAsSpan(buf.get());
				if (!span.empty())
					certificates.push_back(ri_der_certificate{span.data(), span.size()});
			}
		}

		const bool is_local_scheme = !url.is_valid() || url.SchemeIs(url::kAboutScheme) ||
									 url.SchemeIsFile() || url.SchemeIs("chrome") ||
									 url.SchemeIs("chrome-extension") || url.SchemeIs("devtools") ||
									 url.SchemeIs("view-source");
		if (is_local_scheme) {
			info.state = RI_SECURITY_STATE_LOCAL;
		} else if (url.SchemeIsCryptographic()) {
			if (ssl.initialized && ssl.certificate) {
				if (has_cert_error) {
					info.state = RI_SECURITY_STATE_INSECURE;
				} else if (has_mixed) {
					info.state = RI_SECURITY_STATE_MIXED;
				} else if (level == security_state::SECURE) {
					info.state = RI_SECURITY_STATE_SECURE;
				} else {
					info.state = RI_SECURITY_STATE_INSECURE;
				}
			} else {
				info.state = RI_SECURITY_STATE_INSECURE;
			}
		} else if (net::IsLocalhost(url)) {
			info.state = RI_SECURITY_STATE_LOCAL;
		} else {
			info.state = RI_SECURITY_STATE_INSECURE;
		}
	}

	info.subject_name = subject_name.c_str();
	info.issuer_name = issuer_name.c_str();
	info.certificates = certificates.empty() ? nullptr : certificates.data();
	info.cert_count = certificates.size();
	callback(context, &info);
	return RI_OK;
}

ri_status TabGetNavigationStack(ri_handle id, ri_navigation_stack_callback callback,
								void *context) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!callback)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;

	auto &controller = tab->contents()->GetController();
	const int count = controller.GetEntryCount();
	const int current_index = controller.GetCurrentEntryIndex();

	struct OwnedNavEntry {
		int32_t index = 0;
		std::string title;
		std::string url;
	};
	std::vector<OwnedNavEntry> owned;
	owned.reserve(count > 0 ? static_cast<size_t>(count) : 0u);
	for (int i = 0; i < count; ++i) {
		auto *entry = controller.GetEntryAtIndex(i);
		OwnedNavEntry item;
		item.index = i;
		if (entry) {
			const auto &raw_title = entry->GetTitle();
			item.title =
				base::UTF16ToUTF8(raw_title.empty() ? entry->GetTitleForDisplay() : raw_title);
			item.url = entry->GetVirtualURL().spec();
		}
		owned.push_back(std::move(item));
	}

	std::vector<ri_navigation_entry> c_entries;
	c_entries.reserve(owned.size());
	for (const auto &item : owned) {
		c_entries.push_back(ri_navigation_entry{item.index, item.title.c_str(), item.url.c_str()});
	}

	ri_navigation_stack stack{};
	stack.struct_size = sizeof(stack);
	stack.current_index = current_index;
	stack.entries = c_entries.empty() ? nullptr : c_entries.data();
	stack.entry_count = c_entries.size();
	callback(context, &stack);
	return RI_OK;
}

ri_status TabGoToNavigationIndex(ri_handle id, int32_t index) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	auto &controller = tab->contents()->GetController();
	const int count = controller.GetEntryCount();
	if (index < 0 || index >= count)
		return RI_INVALID_ARGUMENT;
	controller.GoToIndex(index);
	return RI_OK;
}

ri_status TabWaitForRenderer(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	return tab->WaitForRenderer();
}

ri_status TabIsFocusedElementEditable(ri_handle id, int *is_editable) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!is_editable)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	*is_editable = tab->contents()->IsFocusedElementEditable() ? 1 : 0;
	return RI_OK;
}

ri_status Evaluate(ri_handle id, uint64_t request, const char *script) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!script)
		return RI_INVALID_ARGUMENT;
	auto *tab = Engine::Get().FindTab(id);
	if (!tab)
		return RI_INVALID_HANDLE;
	if (!tab->contents()->GetPrimaryMainFrame()->IsRenderFrameLive())
		return RI_NOT_READY;
	tab->Evaluate(request, script);
	return RI_OK;
}

} // namespace riarc::sdk

namespace riarc {

void MaybeAddSDKNavigationThrottles(content::NavigationThrottleRegistry &registry) {
	content::NavigationHandle &handle = registry.GetNavigationHandle();
	auto *tab = sdk::Engine::Get().FindTabByContents(handle.GetWebContents());
	if (!tab || !sdk::Tab::ShouldCheckNavigationPolicy(handle))
		return;
	tab->AddNavigationPolicyThrottle(registry);
}

} // namespace riarc
