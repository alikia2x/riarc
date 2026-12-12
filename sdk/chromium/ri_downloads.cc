#include "riarc/sdk/chromium/ri_sdk_internal.h"

#include "base/files/file_path.h"
#include "content/public/browser/download_item_utils.h"
#include "content/public/browser/web_contents.h"
#include <utility>

namespace riarc::sdk {
namespace {

ri_download_state MapDownloadState(download::DownloadItem::DownloadState state) {
	switch (state) {
	case download::DownloadItem::IN_PROGRESS:
		return RI_DOWNLOAD_IN_PROGRESS;
	case download::DownloadItem::COMPLETE:
		return RI_DOWNLOAD_COMPLETED;
	case download::DownloadItem::CANCELLED:
		return RI_DOWNLOAD_CANCELLED;
	case download::DownloadItem::INTERRUPTED:
		return RI_DOWNLOAD_FAILED;
	default:
		return RI_DOWNLOAD_FAILED;
	}
}

ri_handle ResolveDownloadTab(const download::DownloadItem *item) {
	content::WebContents *wc = content::DownloadItemUtils::GetWebContents(item);
	if (!wc)
		wc = content::DownloadItemUtils::GetOriginalWebContents(item);
	if (!wc)
		return 0;
	for (const auto &[tab_id, tab] : Engine::Get().tabs) {
		if (tab->contents() == wc)
			return tab_id;
	}
	return 0;
}

} // namespace

ProfileDownloadObserver::ProfileDownloadObserver(ri_handle profile_handle,
												 content::DownloadManager *manager)
	: profile_handle_(profile_handle), manager_(manager) {
	if (manager_)
		manager_->AddObserver(this);
}

ProfileDownloadObserver::~ProfileDownloadObserver() {
	DetachAll();
}

void ProfileDownloadObserver::OnDownloadCreated(content::DownloadManager *,
												download::DownloadItem *item) {
	if (!item || item_to_id_.contains(item))
		return;
	auto &e = Engine::Get();
	const uint64_t dl_id = e.Next();
	item_to_id_.emplace(item, dl_id);
	e.downloads.emplace(dl_id, item);
	item->AddObserver(this);
	EmitDownload(dl_id, item);
}

void ProfileDownloadObserver::OnDownloadUpdated(download::DownloadItem *item) {
	auto it = item_to_id_.find(item);
	if (it == item_to_id_.end())
		return;
	EmitDownload(it->second, item);
}

void ProfileDownloadObserver::OnDownloadDestroyed(download::DownloadItem *item) {
	auto it = item_to_id_.find(item);
	if (it == item_to_id_.end())
		return;
	Engine::Get().downloads.erase(it->second);
	item->RemoveObserver(this);
	item_to_id_.erase(it);
}

void ProfileDownloadObserver::ManagerGoingDown(content::DownloadManager *manager) {
	if (manager == manager_)
		DetachAll();
}

void ProfileDownloadObserver::DetachAll() {
	auto &e = Engine::Get();
	for (auto &[item, dl_id] : item_to_id_) {
		e.downloads.erase(dl_id);
		item->RemoveObserver(this);
	}
	item_to_id_.clear();
	if (manager_) {
		manager_->RemoveObserver(this);
		manager_ = nullptr;
	}
}

void ProfileDownloadObserver::EmitDownload(uint64_t dl_id, const download::DownloadItem *item) {
	PendingEvent event{RI_DOWNLOAD_UPDATED,	 profile_handle_, ResolveDownloadTab(item), 0, 0, 0, {},
					   item->GetURL().spec()};
	event.boolean_flag = item->IsPaused() ? 1 : 0;
	event.has_download = true;
	event.download_id = dl_id;
	event.download_state = MapDownloadState(item->GetState());
	event.received_bytes = item->GetReceivedBytes();
	event.total_bytes = item->GetTotalBytes();
	event.target_path = item->GetTargetFilePath().AsUTF8Unsafe();
	event.mime_type = item->GetMimeType();
	event.file_name = item->GetFileNameToReportUser().AsUTF8Unsafe();
	Engine::Get().Emit(std::move(event));
}

ri_status DownloadCancel(uint64_t download_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &downloads = Engine::Get().downloads;
	auto it = downloads.find(download_id);
	if (it == downloads.end() || !it->second)
		return RI_INVALID_HANDLE;
	it->second->Cancel(true);
	return RI_OK;
}

ri_status DownloadPause(uint64_t download_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &downloads = Engine::Get().downloads;
	auto it = downloads.find(download_id);
	if (it == downloads.end() || !it->second)
		return RI_INVALID_HANDLE;
	it->second->Pause();
	return RI_OK;
}

ri_status DownloadResume(uint64_t download_id) {
	if (auto status = Engine::UI(); status != RI_OK)
		return status;
	auto &downloads = Engine::Get().downloads;
	auto it = downloads.find(download_id);
	if (it == downloads.end() || !it->second)
		return RI_INVALID_HANDLE;
	it->second->Resume(true);
	return RI_OK;
}

} // namespace riarc::sdk
