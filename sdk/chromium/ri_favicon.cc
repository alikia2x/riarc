#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/functional/bind.h"
#include "base/strings/string_util.h"
#include "base/task/single_thread_task_runner.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "components/favicon/core/favicon_service.h"
#include "components/favicon_base/favicon_types.h"
#include "components/keyed_service/core/service_access_type.h"
#include "ui/gfx/codec/png_codec.h"
#include "ui/gfx/image/image.h"
#include "ui/gfx/image/image_skia.h"
#include "ui/gfx/image/image_skia_rep.h"
#include "url/gurl.h"
#include <utility>

namespace riarc::sdk {

std::vector<uint8_t> EncodeFaviconPNG(const gfx::Image &image) {
	if (image.IsEmpty() || !image.ToImageSkia())
		return {};
	auto rep = image.ToImageSkia()->GetRepresentation(2.0f);
	if (rep.is_null())
		rep = image.ToImageSkia()->GetRepresentation(1.0f);
	if (rep.is_null())
		return {};
	auto png = gfx::PNGCodec::EncodeBGRASkBitmap(rep.GetBitmap(), false);
	return png ? std::move(*png) : std::vector<uint8_t>();
}

FaviconSession::FaviconSession(ri_handle id, ri_handle profile, Profile *native_profile,
							   ri_favicon_callback callback, void *context)
	: id(id), profile(profile), callback(callback), context(context),
	  service(FaviconServiceFactory::GetForProfile(native_profile,
												   ServiceAccessType::EXPLICIT_ACCESS)) {}

FaviconSession::~FaviconSession() {
	++epoch;
	weak.InvalidateWeakPtrs();
	tracker.TryCancelAll();
}

void FaviconSession::Query(uint64_t request, const GURL &page_url) {
	const uint64_t request_epoch = epoch;
	if (!service) {
		base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
			FROM_HERE,
			base::BindOnce(&FaviconSession::Deliver, weak.GetWeakPtr(), request_epoch, request,
						   page_url.spec(), std::string(), std::vector<uint8_t>()));
		return;
	}
	service->GetFaviconImageForPageURL(page_url,
									   base::BindOnce(&FaviconSession::OnFavicon, weak.GetWeakPtr(),
													  request_epoch, request, page_url.spec()),
									   &tracker);
}

void FaviconSession::Cancel() {
	++epoch;
	tracker.TryCancelAll();
}

void FaviconSession::OnFavicon(uint64_t request_epoch, uint64_t request, std::string page_url,
							   const favicon_base::FaviconImageResult &result) {
	if (request_epoch != epoch)
		return;
	auto png = EncodeFaviconPNG(result.image);
	base::SingleThreadTaskRunner::GetCurrentDefault()->PostTask(
		FROM_HERE,
		base::BindOnce(&FaviconSession::Deliver, weak.GetWeakPtr(), request_epoch, request,
					   std::move(page_url), result.icon_url.spec(), std::move(png)));
}

void FaviconSession::Deliver(uint64_t request_epoch, uint64_t request, std::string page_url,
							 std::string icon_url, std::vector<uint8_t> png) {
	if (request_epoch != epoch)
		return;
	ri_favicon_result result{};
	result.struct_size = sizeof(result);
	result.session = id;
	result.request_id = request;
	result.page_url = page_url.c_str();
	result.icon_url = icon_url.c_str();
	result.png = png.empty() ? nullptr : png.data();
	result.png_size = png.size();
	result.found = png.empty() ? 0 : 1;
	// Copy these before calling out: the callback may close this session.
	auto completion = callback;
	void *completion_context = context;
	completion(completion_context, &result);
}

ri_status FaviconOpen(ri_handle profile, ri_favicon_callback callback, void *context,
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
	e.favicons.emplace(
		id, std::make_unique<FaviconSession>(id, profile, it->second.profile, callback, context));
	*out = id;
	return RI_OK;
}

ri_status FaviconClose(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	return Engine::Get().favicons.erase(id) ? RI_OK : RI_INVALID_HANDLE;
}

ri_status FaviconQuery(ri_handle id, uint64_t request, const char *page_url) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	if (!page_url || !base::IsStringUTF8(page_url))
		return RI_INVALID_ARGUMENT;
	GURL url(page_url);
	if (!url.is_valid())
		return RI_INVALID_ARGUMENT;
	auto &sessions = Engine::Get().favicons;
	if (!sessions.contains(id))
		return RI_INVALID_HANDLE;
	sessions.at(id)->Query(request, url);
	return RI_OK;
}

ri_status FaviconCancel(ri_handle id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &sessions = Engine::Get().favicons;
	if (!sessions.contains(id))
		return RI_INVALID_HANDLE;
	sessions.at(id)->Cancel();
	return RI_OK;
}

} // namespace riarc::sdk
