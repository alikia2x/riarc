#import "RIBrowser.h"
#include <unordered_set>
#include <vector>

static std::unordered_set<const void *> &RILiveBrowsers() {
	static std::unordered_set<const void *> browsers;
	return browsers;
}
static NSString *RIString(const char *value) {
	return value ? ([NSString stringWithUTF8String:value] ?: @"") : @"";
}
static uint32_t RICountUTF8CodePoints(const char *value) {
	if (!value)
		return 0;
	uint32_t count = 0;
	for (const unsigned char *p = (const unsigned char *)value; *p != '\0'; ++p) {
		if ((*p & 0xC0u) != 0x80u && count < UINT32_MAX)
			++count;
	}
	return count;
}
static NSDictionary<NSString *, id> *RIDevToolsStateDict(const ri_devtools_state *state) {
	return @{
		@"is_open": @(state->is_open != 0),
		@"is_docked": @(state->is_docked != 0),
		@"dock_side": @(state->dock_side),
		@"has_toolbox": @(state->has_toolbox != 0),
		@"has_inspected_bounds": @(state->has_inspected_bounds != 0),
		@"hide_inspected_contents": @(state->hide_inspected_contents != 0),
		@"inspected_x": @(state->inspected_x),
		@"inspected_y": @(state->inspected_y),
		@"inspected_width": @(state->inspected_width),
		@"inspected_height": @(state->inspected_height)
	};
}
static NSDictionary<NSString *, id> *RIThemeColorDict(const ri_theme_color *color) {
	return @{
		@"has_color": @(color->has_color != 0),
		@"r": @(color->r),
		@"g": @(color->g),
		@"b": @(color->b),
		@"a": @(color->a),
		@"has_theme_color": @(color->has_theme_color != 0),
		@"theme_r": @(color->theme_r),
		@"theme_g": @(color->theme_g),
		@"theme_b": @(color->theme_b),
		@"theme_a": @(color->theme_a),
		@"has_background_color": @(color->has_background_color != 0),
		@"background_r": @(color->background_r),
		@"background_g": @(color->background_g),
		@"background_b": @(color->background_b),
		@"background_a": @(color->background_a)
	};
}
@implementation RIBrowser {
	const ri_api_v2 *_api;
	NSDictionary *_information;
	NSMutableDictionary<NSNumber *, RICaptureHandler> *_captureHandlers;
	NSMutableDictionary<NSNumber *, NSNumber *> *_captureTabs;
	NSMutableDictionary<NSNumber *, RIOmnibarHandler> *_omnibarHandlers;
	NSMutableDictionary<NSNumber *, RIFaviconHandler> *_faviconHandlers;
	NSMutableDictionary<NSNumber *, RIHistoryHandler> *_historyHandlers;
	NSMutableDictionary<NSNumber *, RIImportHandler> *_importHandlers;
	RIDockMenuProvider _dockMenuProvider;
	uint64_t _capabilities;
}
static NSString *RIEventTypeName(ri_event_type eventType) {
	switch (eventType) {
	case RI_PROFILE_READY:
		return @"profile_ready";
	case RI_NAVIGATION_STARTED:
		return @"navigation_started";
	case RI_NAVIGATION_FINISHED:
		return @"navigation_finished";
	case RI_TITLE_CHANGED:
		return @"title_changed";
	case RI_SCRIPT_RESULT:
		return @"script_result";
	case RI_POPUP_CREATED:
		return @"popup_created";
	case RI_RENDERER_TERMINATED:
		return @"renderer_terminated";
	case RI_CLOSE_REQUESTED:
		return @"close_requested";
	case RI_APP_REOPEN_REQUESTED:
		return @"app_reopen_requested";
	case RI_OPEN_URL_REQUESTED:
		return @"open_url_requested";
	case RI_NEW_TAB_REQUESTED:
		return @"new_tab_requested";
	case RI_NEW_WINDOW_REQUESTED:
		return @"new_window_requested";
	case RI_FAVICON_CHANGED:
		return @"favicon_changed";
	case RI_LOAD_PROGRESS_CHANGED:
		return @"load_progress_changed";
	case RI_NAV_STATE_CHANGED:
		return @"navigation_state_changed";
	case RI_AUDIO_STATE_CHANGED:
		return @"audio_state_changed";
	case RI_NAVIGATION_POLICY_REQUESTED:
		return @"navigation_policy_requested";
	case RI_CONTEXT_MENU_REQUESTED:
		return @"context_menu_requested";
	case RI_PERMISSION_REQUESTED:
		return @"permission_requested";
	case RI_FIND_RESULT:
		return @"find_result";
	case RI_DOWNLOAD_UPDATED:
		return @"download_updated";
	case RI_ZOOM_CHANGED:
		return @"zoom_changed";
	case RI_RENDERER_UNRESPONSIVE:
		return @"renderer_unresponsive";
	case RI_RENDERER_RESPONSIVE:
		return @"renderer_responsive";
	case RI_DEVTOOLS_STATE_CHANGED:
		return @"devtools_state_changed";
	case RI_DEVTOOLS_ACTIVATE_REQUESTED:
		return @"devtools_activate_requested";
	case RI_FULLSCREEN_CHANGED:
		return @"fullscreen_changed";
	case RI_THEME_COLOR_CHANGED:
		return @"theme_color_changed";
	case RI_NAVIGATION_COMMITTED:
		return @"navigation_committed";
	case RI_NAVIGATION_ABORTED:
		return @"navigation_aborted";
	case RI_PERMISSION_CANCELLED:
		return @"permission_cancelled";
	case RI_SITE_DATA_CLEARED:
		return @"site_data_cleared";
	case RI_HISTORY_CLEARED:
		return @"history_cleared";
	case RI_EXTENSIONS_CHANGED:
		return @"extensions_changed";
	case RI_EXTENSION_POPUP_OPENED:
		return @"extension_popup_opened";
	case RI_EXTENSION_POPUP_RESIZED:
		return @"extension_popup_resized";
	case RI_EXTENSION_POPUP_CLOSED:
		return @"extension_popup_closed";
	case RI_EXTENSION_PROMPT_REQUESTED:
		return @"extension_prompt_requested";
	case RI_EXTENSION_PROMPT_CANCELLED:
		return @"extension_prompt_cancelled";
	case RI_EXTENSION_INSTALL_COMPLETED:
		return @"extension_install_completed";
	case RI_EXTENSION_INSTALL_FAILED:
		return @"extension_install_failed";
	case RI_AUTH_REQUESTED:
		return @"auth_requested";
	case RI_AUTH_CANCELLED:
		return @"auth_cancelled";
	case RI_JS_DIALOG_REQUESTED:
		return @"js_dialog_requested";
	case RI_JS_DIALOG_CANCELLED:
		return @"js_dialog_cancelled";
	case RI_BEFOREUNLOAD_COMPLETED:
		return @"beforeunload_completed";
	case RI_COLOR_CHOOSER_REQUESTED:
		return @"color_chooser_requested";
	case RI_COLOR_CHOOSER_CANCELLED:
		return @"color_chooser_cancelled";
	case RI_PIP_STATE_CHANGED:
		return @"pip_state_changed";
	case RI_PASSWORD_PROMPT_REQUESTED:
		return @"password_prompt_requested";
	case RI_PASSWORD_PROMPT_CANCELLED:
		return @"password_prompt_cancelled";
	case RI_AUTOFILL_PROMPT_REQUESTED:
		return @"autofill_prompt_requested";
	case RI_AUTOFILL_PROMPT_CANCELLED:
		return @"autofill_prompt_cancelled";
	default:
		return @"unknown";
	}
}
static NSArray<NSDictionary<NSString *, id> *> *RIMenuItemsArray(const ri_context_menu_item *items,
																 size_t count) {
	NSMutableArray<NSDictionary<NSString *, id> *> *out = [NSMutableArray arrayWithCapacity:count];
	for (size_t i = 0; i < count; ++i) {
		const ri_context_menu_item &it = items[i];
		NSMutableDictionary<NSString *, id> *d = [@{
			@"command_id": @(it.command_id),
			@"type": @(it.type),
			@"label": RIString(it.label),
			@"enabled": @(it.enabled != 0),
			@"checked": @(it.checked != 0),
			@"icon_png_size": @(it.icon_png_size)
		} mutableCopy];
		if (it.child_count > 0 && it.children != NULL) {
			d[@"children"] = RIMenuItemsArray(it.children, it.child_count);
		}
		[out addObject:d];
	}
	return out;
}
static void RIReceive(void *context, const ri_event *event) {
	if (!context || !RILiveBrowsers().contains(context) || !event)
		return;
	RIBrowser *browser = (__bridge RIBrowser *)context;
	RIEventHandler handler = browser.eventHandler;
	const size_t min_v2_event_size =
		offsetof(ri_event, favicon_png_size) + sizeof(event->favicon_png_size);
	if (!handler || event->struct_size < min_v2_event_size)
		return;
	NSString *type = RIEventTypeName(event->type);
	NSMutableDictionary *value = [@{
		@"type": type,
		@"profile": @(event->profile),
		@"tab": @(event->tab),
		@"related_tab": @(event->related_tab),
		@"request_id": @(event->request_id),
		@"code": @(event->code),
		@"boolean_flag": @(event->boolean_flag),
		@"url": RIString(event->url),
		@"text": RIString(event->text)
	} mutableCopy];
	if (event->type == RI_TITLE_CHANGED)
		value[@"title"] = RIString(event->text);
	if (event->type == RI_SCRIPT_RESULT)
		value[@"json"] = RIString(event->text);
	if (event->type == RI_FAVICON_CHANGED || event->type == RI_EXTENSION_INSTALL_COMPLETED) {
		if (event->favicon_png != NULL && event->favicon_png_size > 0) {
			NSData *png = [NSData dataWithBytes:event->favicon_png length:event->favicon_png_size];
			value[@"favicon_png_base64"] = [png base64EncodedStringWithOptions:0];
		} else {
			value[@"favicon_png_base64"] = @"";
		}
		value[@"favicon_png_size"] = @(event->favicon_png_size);
	}
	if (event->context_menu != NULL) {
		const ri_context_menu_data *cm = event->context_menu;
		NSMutableDictionary *menuDict = [@{
			@"x": @(cm->x),
			@"y": @(cm->y),
			@"flags": @(cm->flags),
			@"link_url": RIString(cm->link_url),
			@"src_url": RIString(cm->src_url),
			@"selection_text": RIString(cm->selection_text),
			@"dynamic_items": RIMenuItemsArray(cm->dynamic_items, cm->dynamic_item_count)
		} mutableCopy];
		/* Extended context-menu fields and struct_size exist only on Wave 2A+
		 * engines (advertising RI_CAP_SAVE_PAGE). Check that capability before
		 * reading cm->struct_size, then validate struct_size before reading any
		 * appended fields. */
		const BOOL hasExtendedMenu =
			(browser->_capabilities & RI_CAP_SAVE_PAGE) != 0 &&
			cm->struct_size >= offsetof(ri_context_menu_data, dictionary_suggestion_count) +
								   sizeof(cm->dictionary_suggestion_count);
		if (hasExtendedMenu) {
			menuDict[@"page_url"] = RIString(cm->page_url);
			menuDict[@"frame_url"] = RIString(cm->frame_url);
			menuDict[@"misspelled_word"] = RIString(cm->misspelled_word);
			NSMutableArray<NSString *> *suggestions = [NSMutableArray array];
			if (cm->dictionary_suggestions != NULL && cm->dictionary_suggestion_count > 0) {
				for (size_t i = 0; i < cm->dictionary_suggestion_count; ++i) {
					[suggestions addObject:RIString(cm->dictionary_suggestions[i])];
				}
			}
			menuDict[@"dictionary_suggestions"] = suggestions;
		}
		value[@"context_menu"] = menuDict;
	}
	if (event->struct_size >= offsetof(ri_event, devtools) + sizeof(event->devtools) &&
		event->devtools != NULL && event->devtools->struct_size >= sizeof(ri_devtools_state)) {
		value[@"devtools"] = RIDevToolsStateDict(event->devtools);
	}
	if (event->struct_size >= offsetof(ri_event, theme_color) + sizeof(event->theme_color) &&
		event->theme_color != NULL && event->theme_color->struct_size >= sizeof(ri_theme_color)) {
		value[@"theme_color"] = RIThemeColorDict(event->theme_color);
	}
	if (event->struct_size >= offsetof(ri_event, navigation) + sizeof(event->navigation) &&
		event->navigation != NULL && event->navigation->struct_size >= sizeof(ri_navigation_data)) {
		value[@"navigation"] = @{
			@"document_epoch": @(event->navigation->document_epoch),
			@"is_same_document": @(event->navigation->is_same_document != 0),
			@"is_error_page": @(event->navigation->is_error_page != 0),
			@"net_error_code": @(event->navigation->net_error_code)
		};
	}
	if (event->struct_size >= offsetof(ri_event, page_url) + sizeof(event->page_url) &&
		event->page_url != NULL) {
		value[@"page_url"] = RIString(event->page_url);
	}
	if (event->struct_size >=
			offsetof(ri_event, extension_popup) + sizeof(event->extension_popup) &&
		event->extension_popup != NULL &&
		event->extension_popup->struct_size >= sizeof(ri_extension_popup_data)) {
		value[@"extension_popup"] = @{
			@"popup": @(event->extension_popup->popup),
			@"extension_id": RIString(event->extension_popup->extension_id),
			@"width": @(event->extension_popup->width),
			@"height": @(event->extension_popup->height)
		};
	}
	if (event->struct_size >=
			offsetof(ri_event, extension_prompt) + sizeof(event->extension_prompt) &&
		event->extension_prompt != NULL &&
		event->extension_prompt->struct_size >= sizeof(ri_extension_prompt_data)) {
		const ri_extension_prompt_data *p = event->extension_prompt;
		NSMutableArray<NSString *> *warnings =
			[NSMutableArray arrayWithCapacity:p->permission_warning_count];
		for (size_t i = 0; i < p->permission_warning_count; ++i) {
			[warnings addObject:RIString(p->permission_warnings[i])];
		}
		value[@"extension_prompt"] = @{
			@"kind": @(p->kind),
			@"extension_id": RIString(p->extension_id),
			@"extension_name": RIString(p->extension_name),
			@"extension_version": RIString(p->extension_version),
			@"title": RIString(p->title),
			@"message": RIString(p->message),
			@"accept_label": RIString(p->accept_label),
			@"cancel_label": RIString(p->cancel_label),
			@"permissions_heading": RIString(p->permissions_heading),
			@"permission_warnings": warnings,
			@"icon_png_size": @(p->icon_png_size),
			@"show_checkbox": @(p->show_checkbox != 0),
			@"checkbox_label": RIString(p->checkbox_label)
		};
	}
	if (event->struct_size >= offsetof(ri_event, auth_challenge) + sizeof(event->auth_challenge) &&
		event->auth_challenge != NULL &&
		event->auth_challenge->struct_size >= sizeof(ri_auth_challenge_data)) {
		const ri_auth_challenge_data *a = event->auth_challenge;
		value[@"auth_challenge"] = @{
			@"origin": RIString(a->origin),
			@"host": RIString(a->host),
			@"port": @(a->port),
			@"realm": RIString(a->realm),
			@"scheme": RIString(a->scheme),
			@"is_proxy": @(a->is_proxy != 0)
		};
	}
	if (event->struct_size >= offsetof(ri_event, js_dialog) + sizeof(event->js_dialog) &&
		event->js_dialog != NULL && event->js_dialog->struct_size >= sizeof(ri_js_dialog_data)) {
		const ri_js_dialog_data *d = event->js_dialog;
		value[@"js_dialog"] = @{
			@"type": @(d->type),
			@"message": RIString(d->message),
			@"default_prompt_text": RIString(d->default_prompt_text),
			@"is_reload": @(d->is_reload != 0)
		};
	}
	if (event->struct_size >= offsetof(ri_event, color_chooser) + sizeof(event->color_chooser) &&
		event->color_chooser != NULL &&
		event->color_chooser->struct_size >= sizeof(ri_color_chooser_data)) {
		const ri_color_chooser_data *c = event->color_chooser;
		value[@"color_chooser"] = @{@"r": @(c->r), @"g": @(c->g), @"b": @(c->b), @"a": @(c->a)};
	}
	const size_t min_password_prompt_size =
		offsetof(ri_password_prompt_data, can_never_save) +
		sizeof(((const ri_password_prompt_data *)0)->can_never_save);
	if (event->struct_size >=
			offsetof(ri_event, password_prompt) + sizeof(event->password_prompt) &&
		event->password_prompt != NULL &&
		event->password_prompt->struct_size >= min_password_prompt_size) {
		const ri_password_prompt_data *p = event->password_prompt;
		const size_t min_length_size =
			offsetof(ri_password_prompt_data, password_length) + sizeof(p->password_length);
		const uint32_t passwordLength = (p->struct_size >= min_length_size)
											? p->password_length
											: RICountUTF8CodePoints(p->password);
		value[@"password_prompt"] = @{
			@"kind": @(p->kind),
			@"origin": RIString(p->origin),
			@"username": RIString(p->username),
			@"password_length": @(passwordLength),
			@"can_never_save": @(p->can_never_save != 0)
		};
	}
	if (event->struct_size >=
			offsetof(ri_event, autofill_prompt) + sizeof(event->autofill_prompt) &&
		event->autofill_prompt != NULL &&
		event->autofill_prompt->struct_size >= sizeof(ri_autofill_prompt_data)) {
		const ri_autofill_prompt_data *af = event->autofill_prompt;
		value[@"autofill_prompt"] = @{
			@"kind": @(af->kind),
			@"title": RIString(af->title),
			@"summary": RIString(af->summary),
			@"detail": RIString(af->detail),
			@"accept_label": RIString(af->accept_label),
			@"decline_label": RIString(af->decline_label),
			@"full_name": RIString(af->full_name),
			@"street_address": RIString(af->street_address),
			@"city": RIString(af->city),
			@"state": RIString(af->state),
			@"postal_code": RIString(af->postal_code),
			@"country_code": RIString(af->country_code),
			@"phone_number": RIString(af->phone_number),
			@"email_address": RIString(af->email_address),
			@"card_holder_name": RIString(af->card_holder_name),
			@"card_last_four": RIString(af->card_last_four),
			@"card_network": RIString(af->card_network),
			@"card_exp_month": @(af->card_exp_month),
			@"card_exp_year": @(af->card_exp_year),
			@"is_upload_save": @(af->is_upload_save != 0)
		};
	}
	if (event->download != NULL) {
		const ri_download_data *dl = event->download;
		value[@"download"] = @{
			@"download_id": @(dl->download_id),
			@"state": @(dl->state),
			@"received_bytes": @(dl->received_bytes),
			@"total_bytes": @(dl->total_bytes),
			@"target_path": RIString(dl->target_path),
			@"mime_type": RIString(dl->mime_type),
			@"file_name": RIString(dl->file_name)
		};
	}
	handler(value);
}
static void *RIProvideDockMenu(void *context) {
	if (!context || !RILiveBrowsers().contains(context))
		return NULL;
	RIBrowser *browser = (__bridge RIBrowser *)context;
	NSMenu *menu = [browser buildDockMenu];
	return menu ? (__bridge_retained void *)menu : NULL;
}
static void RIReceiveOmnibar(void *context, const ri_omnibar_snapshot *snapshot) {
	if (!context || !RILiveBrowsers().contains(context) || !snapshot)
		return;
	RIBrowser *browser = (__bridge RIBrowser *)context;
	[browser handleOmnibarSnapshot:snapshot];
}
static void RIReceiveCapture(void *context, const ri_capture_result *result) {
	if (!context || !RILiveBrowsers().contains(context) || !result ||
		result->struct_size < sizeof(ri_capture_result))
		return;
	RIBrowser *browser = (__bridge RIBrowser *)context;
	[browser handleCaptureResult:result];
}
static void RIReceiveSecurityInfo(void *context, const ri_security_info *info) {
	if (!context || !info || info->struct_size < sizeof(ri_security_info))
		return;
	NSMutableArray<NSString *> *certs = [NSMutableArray arrayWithCapacity:info->cert_count];
	for (size_t i = 0; i < info->cert_count; ++i) {
		NSData *der = [NSData dataWithBytes:info->certificates[i].der
									 length:info->certificates[i].der_size];
		[certs addObject:[der base64EncodedStringWithOptions:0]];
	}
	NSDictionary *dict = @{
		@"state": @(info->state),
		@"has_cert_error": @(info->has_cert_error != 0),
		@"has_mixed_content": @(info->has_mixed_content != 0),
		@"cert_status": @(info->cert_status),
		@"subject_name": RIString(info->subject_name),
		@"issuer_name": RIString(info->issuer_name),
		@"valid_start_us": @(info->valid_start_us),
		@"valid_expiry_us": @(info->valid_expiry_us),
		@"cert_count": @(info->cert_count),
		@"certificates_der_base64": certs
	};
	NSDictionary *__strong *outSlot = (NSDictionary * __strong *)context;
	*outSlot = dict;
}
static void RIReceiveNavigationStack(void *context, const ri_navigation_stack *stack) {
	if (!context || !stack || stack->struct_size < sizeof(ri_navigation_stack))
		return;
	NSMutableArray<NSDictionary *> *entries = [NSMutableArray arrayWithCapacity:stack->entry_count];
	for (size_t i = 0; i < stack->entry_count; ++i) {
		[entries addObject:@{
			@"index": @(stack->entries[i].index),
			@"title": RIString(stack->entries[i].title),
			@"url": RIString(stack->entries[i].url)
		}];
	}
	NSDictionary *dict = @{@"current_index": @(stack->current_index), @"entries": entries};
	NSDictionary *__strong *outSlot = (NSDictionary * __strong *)context;
	*outSlot = dict;
}
- (nullable NSMenu *)buildDockMenu {
	return _dockMenuProvider ? _dockMenuProvider() : nil;
}
- (void)handleCaptureResult:(const ri_capture_result *)result {
	NSNumber *key = @(result->request_id);
	RICaptureHandler handler = _captureHandlers[key];
	[_captureHandlers removeObjectForKey:key];
	[_captureTabs removeObjectForKey:key];
	if (!handler)
		return;
	NSData *png = result->png && result->png_size > 0
					  ? [NSData dataWithBytes:result->png length:result->png_size]
					  : [NSData data];
	handler(@{
		@"tab": @(result->tab),
		@"request_id": @(result->request_id),
		@"status": @(result->status),
		@"png_size": @(result->png_size),
		@"png_base64": [png base64EncodedStringWithOptions:0],
		@"pixel_width": @(result->pixel_width),
		@"pixel_height": @(result->pixel_height)
	});
}
- (void)handleOmnibarSnapshot:(const ri_omnibar_snapshot *)snapshot {
	RIOmnibarHandler handler = _omnibarHandlers[@(snapshot->session)];
	if (!handler)
		return;
	const BOOL capabilitySet = (_capabilities & RI_CAP_OMNIBAR_METADATA) != 0;
	const uint32_t snapshotSize = capabilitySet ? snapshot->struct_size : 0;
	const BOOL hasCandidateSizeField =
		capabilitySet && snapshotSize >= offsetof(ri_omnibar_snapshot, candidate_struct_size) +
											 sizeof(snapshot->candidate_struct_size);
	const uint32_t candidateSize = hasCandidateSizeField ? snapshot->candidate_struct_size : 0;
	const size_t preExtensionStride = offsetof(ri_omnibar_candidate, inline_autocompletion);
	const size_t candidateStride =
		candidateSize >= preExtensionStride ? candidateSize : preExtensionStride;
	const BOOL hasInlineField =
		hasCandidateSizeField &&
		candidateSize >= offsetof(ri_omnibar_candidate, inline_autocompletion) +
							 sizeof(((const ri_omnibar_candidate *)0)->inline_autocompletion);
	const BOOL hasCategoryField =
		hasCandidateSizeField &&
		candidateSize >= offsetof(ri_omnibar_candidate, category) +
							 sizeof(((const ri_omnibar_candidate *)0)->category);
	const BOOL hasMetadata = hasInlineField && hasCategoryField;
	NSMutableArray<NSDictionary *> *items = [NSMutableArray arrayWithCapacity:snapshot->count];
	if (snapshot->candidates != NULL) {
		const uint8_t *base = (const uint8_t *)snapshot->candidates;
		for (size_t i = 0; i < snapshot->count; ++i) {
			const ri_omnibar_candidate *c =
				(const ri_omnibar_candidate *)(base + i * candidateStride);
			NSMutableDictionary *entry = [@{
				@"candidate_id": @(c->candidate_id),
				@"url": RIString(c->url),
				@"contents": RIString(c->contents),
				@"description": RIString(c->description),
				@"fill_into_edit": RIString(c->fill_into_edit),
				@"is_default": @(c->is_default != 0),
				@"is_search": @(c->is_search != 0)
			} mutableCopy];
			if (hasInlineField)
				entry[@"inline_autocompletion"] = RIString(c->inline_autocompletion);
			if (hasCategoryField)
				entry[@"category"] = @(c->category);
			[items addObject:entry];
		}
	}
	NSMutableDictionary *dict = [@{
		@"session": @(snapshot->session),
		@"request_id": @(snapshot->request_id),
		@"generation": @(snapshot->generation),
		@"done": @(snapshot->done != 0),
		@"has_metadata": @(hasMetadata),
		@"candidates": items
	} mutableCopy];
	if (hasCandidateSizeField) {
		dict[@"struct_size"] = @(snapshotSize);
		dict[@"candidate_struct_size"] = @(candidateSize);
	}
	handler(dict);
}
static void RIReceiveFavicon(void *context, const ri_favicon_result *result) {
	if (!context || !result || !RILiveBrowsers().count(context))
		return;
	RIBrowser *browser = (__bridge RIBrowser *)context;
	RIFaviconHandler handler = browser->_faviconHandlers[@(result->session)];
	if (!handler)
		return;
	NSString *pngBase64 = @"";
	if (result->png && result->png_size > 0) {
		NSData *data = [NSData dataWithBytes:result->png length:result->png_size];
		pngBase64 = [data base64EncodedStringWithOptions:0] ?: @"";
	}
	handler(@{
		@"session": @(result->session),
		@"request_id": @(result->request_id),
		@"page_url": RIString(result->page_url),
		@"icon_url": RIString(result->icon_url),
		@"png_size": @(result->png_size),
		@"png_base64": pngBase64,
		@"found": @(result->found != 0)
	});
}
static void RIReceiveHistory(void *context, const ri_history_page *page) {
	if (!context || !page || !RILiveBrowsers().count(context))
		return;
	RIBrowser *browser = (__bridge RIBrowser *)context;
	RIHistoryHandler handler = browser->_historyHandlers[@(page->session)];
	if (!handler)
		return;
	NSMutableArray *entries = [NSMutableArray arrayWithCapacity:page->count];
	for (size_t i = 0; i < page->count; ++i) {
		const ri_history_entry *e = &page->entries[i];
		[entries addObject:@{
			@"url": RIString(e->url),
			@"title": RIString(e->title),
			@"visit_time_us": @(e->visit_time_us),
			@"visit_count": @(e->visit_count)
		}];
	}
	handler(@{
		@"session": @(page->session),
		@"request_id": @(page->request_id),
		@"entries": entries,
		@"next_end_time_us": @(page->next_end_time_us),
		@"has_more": @(page->has_more != 0)
	});
}
static void RIReceiveImport(void *context, const ri_import_result *result) {
	if (!context || !result || !RILiveBrowsers().count(context))
		return;
	RIBrowser *browser = (__bridge RIBrowser *)context;
	NSNumber *key = @(result->request_id);
	RIImportHandler handler = browser->_importHandlers[key];
	if (!handler)
		return;
	[browser->_importHandlers removeObjectForKey:key];
	handler(@{
		@"profile": @(result->profile),
		@"request_id": @(result->request_id),
		@"status": @(result->status),
		@"imported_count": @(result->imported_count),
		@"skipped_count": @(result->skipped_count),
		@"failed_count": @(result->failed_count)
	});
}
- (instancetype)initWithAPI:(const ri_api_v2 *)api {
	if (!api || api->api_version != RI_API_VERSION_2)
		return nil;
	if ((self = [super init])) {
		_api = api;
		_captureHandlers = [NSMutableDictionary dictionary];
		_captureTabs = [NSMutableDictionary dictionary];
		_omnibarHandlers = [NSMutableDictionary dictionary];
		_faviconHandlers = [NSMutableDictionary dictionary];
		_historyHandlers = [NSMutableDictionary dictionary];
		_importHandlers = [NSMutableDictionary dictionary];
		RILiveBrowsers().insert((__bridge const void *)self);
		ri_sdk_info info = {};
		info.struct_size = sizeof(info);
		if (_api->get_info(&info) != RI_OK) {
			RILiveBrowsers().erase((__bridge const void *)self);
			return nil;
		}
		_capabilities = info.capabilities;
		const BOOL hasClearSiteData =
			_api->struct_size >= offsetof(ri_api_v2, profile_clear_site_data) +
									 sizeof(_api->profile_clear_site_data) &&
			_api->profile_clear_site_data != NULL;
		const BOOL hasClearSiteCache =
			_api->struct_size >= offsetof(ri_api_v2, profile_clear_site_cache) +
									 sizeof(_api->profile_clear_site_cache) &&
			_api->profile_clear_site_cache != NULL;
		const BOOL hasClearSiteCookies =
			_api->struct_size >= offsetof(ri_api_v2, profile_clear_site_cookies) +
									 sizeof(_api->profile_clear_site_cookies) &&
			_api->profile_clear_site_cookies != NULL;
		const BOOL hasDevToolsAction =
			_api->struct_size >=
				offsetof(ri_api_v2, tab_devtools_action) + sizeof(_api->tab_devtools_action) &&
			_api->tab_devtools_action != NULL;
		const BOOL hasCapturePage = _api->struct_size >= offsetof(ri_api_v2, tab_capture_page) +
															 sizeof(_api->tab_capture_page) &&
									_api->tab_capture_page != NULL;
		const BOOL hasSecurityInfo =
			_api->struct_size >=
				offsetof(ri_api_v2, tab_get_security_info) + sizeof(_api->tab_get_security_info) &&
			_api->tab_get_security_info != NULL;
		const BOOL hasNavigationStack =
			_api->struct_size >= offsetof(ri_api_v2, tab_get_navigation_stack) +
									 sizeof(_api->tab_get_navigation_stack) &&
			_api->tab_get_navigation_stack != NULL;
		const BOOL hasGoToNavigationIndex =
			_api->struct_size >= offsetof(ri_api_v2, tab_go_to_navigation_index) +
									 sizeof(_api->tab_go_to_navigation_index) &&
			_api->tab_go_to_navigation_index != NULL;
		const BOOL hasGetDevToolsState =
			_api->struct_size >= offsetof(ri_api_v2, tab_get_devtools_state) +
									 sizeof(_api->tab_get_devtools_state) &&
			_api->tab_get_devtools_state != NULL;
		const BOOL hasAttachDevTools =
			_api->struct_size >=
				offsetof(ri_api_v2, tab_attach_devtools) + sizeof(_api->tab_attach_devtools) &&
			_api->tab_attach_devtools != NULL;
		const BOOL hasSetDevToolsVisible =
			_api->struct_size >= offsetof(ri_api_v2, tab_set_devtools_visible) +
									 sizeof(_api->tab_set_devtools_visible) &&
			_api->tab_set_devtools_visible != NULL;
		const BOOL hasFocusDevTools = _api->struct_size >= offsetof(ri_api_v2, tab_focus_devtools) +
															   sizeof(_api->tab_focus_devtools) &&
									  _api->tab_focus_devtools != NULL;
		const BOOL hasSetDevToolsDockSide =
			_api->struct_size >= offsetof(ri_api_v2, tab_devtools_set_dock_side) +
									 sizeof(_api->tab_devtools_set_dock_side) &&
			_api->tab_devtools_set_dock_side != NULL;
		const BOOL hasDevToolsEditCommand =
			_api->struct_size >= offsetof(ri_api_v2, tab_devtools_execute_edit_command) +
									 sizeof(_api->tab_devtools_execute_edit_command) &&
			_api->tab_devtools_execute_edit_command != NULL;
		const BOOL hasCancelCapture = _api->struct_size >= offsetof(ri_api_v2, tab_cancel_capture) +
															   sizeof(_api->tab_cancel_capture) &&
									  _api->tab_cancel_capture != NULL;
		const BOOL hasDeleteProfileData =
			_api->struct_size >=
				offsetof(ri_api_v2, profile_delete_data) + sizeof(_api->profile_delete_data) &&
			_api->profile_delete_data != NULL;
		const BOOL hasExitFullscreen =
			_api->struct_size >=
				offsetof(ri_api_v2, tab_exit_fullscreen) + sizeof(_api->tab_exit_fullscreen) &&
			_api->tab_exit_fullscreen != NULL;
		const BOOL hasGetThemeColor =
			_api->struct_size >=
				offsetof(ri_api_v2, tab_get_theme_color) + sizeof(_api->tab_get_theme_color) &&
			_api->tab_get_theme_color != NULL;
		const BOOL hasSetDockMenuCallback =
			_api->struct_size >= offsetof(ri_api_v2, set_dock_menu_callback) +
									 sizeof(_api->set_dock_menu_callback) &&
			_api->set_dock_menu_callback != NULL;
		const BOOL hasWindowRegister = _api->struct_size >= offsetof(ri_api_v2, window_register) +
																sizeof(_api->window_register) &&
									   _api->window_register != NULL;
		const BOOL hasWindowUnregister =
			_api->struct_size >=
				offsetof(ri_api_v2, window_unregister) + sizeof(_api->window_unregister) &&
			_api->window_unregister != NULL;
		const BOOL hasWindowSetActive =
			_api->struct_size >=
				offsetof(ri_api_v2, window_set_active) + sizeof(_api->window_set_active) &&
			_api->window_set_active != NULL;
		const BOOL hasWindowSyncTabs = _api->struct_size >= offsetof(ri_api_v2, window_sync_tabs) +
																sizeof(_api->window_sync_tabs) &&
									   _api->window_sync_tabs != NULL;
		const BOOL hasFocusedEditable =
			_api->struct_size >= offsetof(ri_api_v2, tab_is_focused_element_editable) +
									 sizeof(_api->tab_is_focused_element_editable) &&
			_api->tab_is_focused_element_editable != NULL;
		const BOOL hasExtensionsAPI =
			_api->struct_size >= offsetof(ri_api_v2, profile_dispatch_extension_accelerator) +
									 sizeof(_api->profile_dispatch_extension_accelerator) &&
			_api->profile_list_extensions != NULL && _api->profile_set_extension_pinned != NULL &&
			_api->profile_move_pinned_extension != NULL &&
			_api->profile_set_extension_enabled != NULL &&
			_api->profile_uninstall_extension != NULL &&
			_api->profile_install_unpacked_extension != NULL &&
			_api->profile_install_crx_extension != NULL &&
			_api->tab_invoke_extension_action != NULL && _api->extension_popup_attach != NULL &&
			_api->extension_popup_detach != NULL && _api->extension_popup_focus != NULL &&
			_api->extension_popup_close != NULL && _api->extension_popup_inspect != NULL &&
			_api->tab_query_extension_action_menu != NULL &&
			_api->extension_action_menu_execute != NULL &&
			_api->extension_action_menu_dismiss != NULL && _api->extension_respond_prompt != NULL &&
			_api->profile_list_extension_commands != NULL &&
			_api->profile_dispatch_extension_command != NULL &&
			_api->profile_dispatch_extension_accelerator != NULL;
		const BOOL hasImportAPI =
			_api->struct_size >= offsetof(ri_api_v2, profile_import_autofill) +
									 sizeof(_api->profile_import_autofill) &&
			_api->profile_import_history != NULL && _api->profile_import_favicons != NULL &&
			_api->profile_import_extensions != NULL && _api->profile_import_passwords != NULL &&
			_api->profile_import_cookies != NULL && _api->profile_import_search_engines != NULL &&
			_api->profile_import_autofill != NULL;
		_information = @{
			@"api_version": @(info.api_version),
			@"engine": RIString(info.engine),
			@"engine_version": RIString(info.engine_version),
			@"engine_revision": RIString(info.engine_revision),
			@"capabilities": @(info.capabilities),
			@"site_clearing_api": @{
				@"clear_site_data": @(hasClearSiteData),
				@"clear_site_cache": @(hasClearSiteCache),
				@"clear_site_cookies": @(hasClearSiteCookies)
			},
			@"v2_extended_api": @{
				@"tab_devtools_action": @(hasDevToolsAction),
				@"tab_capture_page": @(hasCapturePage),
				@"tab_get_security_info": @(hasSecurityInfo),
				@"tab_get_navigation_stack": @(hasNavigationStack),
				@"tab_go_to_navigation_index": @(hasGoToNavigationIndex),
				@"tab_get_devtools_state": @(hasGetDevToolsState),
				@"tab_attach_devtools": @(hasAttachDevTools),
				@"tab_set_devtools_visible": @(hasSetDevToolsVisible),
				@"tab_focus_devtools": @(hasFocusDevTools),
				@"tab_devtools_set_dock_side": @(hasSetDevToolsDockSide),
				@"tab_devtools_execute_edit_command": @(hasDevToolsEditCommand),
				@"tab_cancel_capture": @(hasCancelCapture),
				@"profile_delete_data": @(hasDeleteProfileData),
				@"tab_exit_fullscreen": @(hasExitFullscreen),
				@"tab_get_theme_color": @(hasGetThemeColor),
				@"set_dock_menu_callback": @(hasSetDockMenuCallback),
				@"window_register": @(hasWindowRegister),
				@"window_unregister": @(hasWindowUnregister),
				@"window_set_active": @(hasWindowSetActive),
				@"window_sync_tabs": @(hasWindowSyncTabs),
				@"tab_is_focused_element_editable": @(hasFocusedEditable),
				@"extensions_api": @(hasExtensionsAPI),
				@"browser_import_api": @(hasImportAPI)
			}
		};
		if (_api->set_event_callback(RIReceive, (__bridge void *)self) != RI_OK) {
			RILiveBrowsers().erase((__bridge const void *)self);
			return nil;
		}
	}
	return self;
}
- (NSDictionary *)information {
	return _information;
}
- (ri_handle)openProfile:(NSString *)key {
	ri_handle handle = 0;
	if (_api)
		_api->profile_open(key.UTF8String, &handle);
	return handle;
}
- (ri_handle)createTabInProfile:(ri_handle)profile URL:(NSString *)url {
	ri_handle handle = 0;
	if (_api)
		_api->tab_create(profile, url.UTF8String, &handle);
	return handle;
}
- (ri_status)closeProfile:(ri_handle)p {
	return _api ? _api->profile_close(p) : RI_NOT_READY;
}
- (ri_status)closeTab:(ri_handle)t {
	for (NSNumber *reqKey in _captureTabs.allKeys) {
		if ([_captureTabs[reqKey] unsignedLongLongValue] == t) {
			[_captureTabs removeObjectForKey:reqKey];
			[_captureHandlers removeObjectForKey:reqKey];
		}
	}
	return _api ? _api->tab_close(t) : RI_NOT_READY;
}
- (ri_status)attachTab:(ri_handle)t toView:(NSView *)view {
	if (!_api)
		return RI_NOT_READY;
	return view ? _api->tab_attach(t, (__bridge void *)view) : _api->tab_detach(t);
}
- (ri_status)setTab:(ri_handle)t visible:(BOOL)v {
	return _api ? _api->tab_set_visible(t, v) : RI_NOT_READY;
}
- (ri_status)focusTab:(ri_handle)t {
	return _api ? _api->tab_focus(t) : RI_NOT_READY;
}
- (ri_status)navigateTab:(ri_handle)t URL:(NSString *)url {
	return _api ? _api->tab_navigate(t, url.UTF8String) : RI_NOT_READY;
}
- (ri_status)goBack:(ri_handle)t {
	return _api ? _api->tab_back(t) : RI_NOT_READY;
}
- (ri_status)goForward:(ri_handle)t {
	return _api ? _api->tab_forward(t) : RI_NOT_READY;
}
- (ri_status)reload:(ri_handle)t {
	return _api ? _api->tab_reload(t, 0) : RI_NOT_READY;
}
- (ri_status)respondNavigationPolicy:(uint64_t)requestID
							decision:(ri_navigation_policy_decision)decision {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->tab_respond_navigation_policy)
		return RI_UNSUPPORTED;
	return _api->tab_respond_navigation_policy(requestID, decision);
}
- (ri_status)evaluateTab:(ri_handle)t request:(uint64_t)r script:(NSString *)script {
	return _api ? _api->tab_evaluate_javascript(t, r, script.UTF8String) : RI_NOT_READY;
}
- (ri_status)clearSiteDataForProfile:(ri_handle)profile origin:(NSString *)origin {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, profile_clear_site_data) + sizeof(_api->profile_clear_site_data) ||
		!_api->profile_clear_site_data)
		return RI_UNSUPPORTED;
	return _api->profile_clear_site_data(profile, origin.UTF8String);
}
- (ri_status)clearSiteCacheForProfile:(ri_handle)profile origin:(NSString *)origin {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_clear_site_cache) +
								sizeof(_api->profile_clear_site_cache) ||
		!_api->profile_clear_site_cache)
		return RI_UNSUPPORTED;
	return _api->profile_clear_site_cache(profile, origin.UTF8String);
}
- (ri_status)clearSiteCookiesForProfile:(ri_handle)profile origin:(NSString *)origin {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_clear_site_cookies) +
								sizeof(_api->profile_clear_site_cookies) ||
		!_api->profile_clear_site_cookies)
		return RI_UNSUPPORTED;
	return _api->profile_clear_site_cookies(profile, origin.UTF8String);
}
- (ri_status)deleteHistoryURL:(NSString *)url forProfile:(ri_handle)profile {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_delete_history_url) +
								sizeof(_api->profile_delete_history_url) ||
		!_api->profile_delete_history_url)
		return RI_UNSUPPORTED;
	return _api->profile_delete_history_url(profile, url.UTF8String);
}
- (ri_status)devtoolsAction:(ri_devtools_action)action forTab:(ri_handle)tab {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_devtools_action) + sizeof(_api->tab_devtools_action) ||
		!_api->tab_devtools_action)
		return RI_UNSUPPORTED;
	return _api->tab_devtools_action(tab, action);
}
- (ri_status)closeDevToolsForTab:(ri_handle)tab {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->tab_close_devtools)
		return RI_UNSUPPORTED;
	return _api->tab_close_devtools(tab);
}
- (ri_status)devtoolsStateForTab:(ri_handle)tab
						outState:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outState {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_get_devtools_state) + sizeof(_api->tab_get_devtools_state) ||
		!_api->tab_get_devtools_state)
		return RI_UNSUPPORTED;
	ri_devtools_state state = {};
	state.struct_size = sizeof(state);
	ri_status status = _api->tab_get_devtools_state(tab, &state);
	if (status == RI_OK && outState)
		*outState = RIDevToolsStateDict(&state);
	return status;
}
- (ri_status)attachDevToolsForTab:(ri_handle)tab toView:(nullable NSView *)view {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_attach_devtools) + sizeof(_api->tab_attach_devtools) ||
		!_api->tab_attach_devtools)
		return RI_UNSUPPORTED;
	return _api->tab_attach_devtools(tab, view ? (__bridge void *)view : NULL);
}
- (ri_status)setDevToolsForTab:(ri_handle)tab visible:(BOOL)visible {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_set_devtools_visible) +
								sizeof(_api->tab_set_devtools_visible) ||
		!_api->tab_set_devtools_visible)
		return RI_UNSUPPORTED;
	return _api->tab_set_devtools_visible(tab, visible ? 1 : 0);
}
- (ri_status)focusDevToolsForTab:(ri_handle)tab {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_focus_devtools) + sizeof(_api->tab_focus_devtools) ||
		!_api->tab_focus_devtools)
		return RI_UNSUPPORTED;
	return _api->tab_focus_devtools(tab);
}
- (ri_status)setDevToolsDockSide:(ri_devtools_dock_side)dockSide forTab:(ri_handle)tab {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_devtools_set_dock_side) +
								sizeof(_api->tab_devtools_set_dock_side) ||
		!_api->tab_devtools_set_dock_side)
		return RI_UNSUPPORTED;
	return _api->tab_devtools_set_dock_side(tab, dockSide);
}
- (ri_status)executeDevToolsEditCommand:(NSString *)command forTab:(ri_handle)tab {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_devtools_execute_edit_command) +
								sizeof(_api->tab_devtools_execute_edit_command) ||
		!_api->tab_devtools_execute_edit_command)
		return RI_UNSUPPORTED;
	return _api->tab_devtools_execute_edit_command(tab, command.UTF8String);
}
- (ri_status)captureTab:(ri_handle)tab
				request:(uint64_t)request
				options:(const ri_capture_options *)options
			 completion:(RICaptureHandler)completion {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_capture_page) + sizeof(_api->tab_capture_page) ||
		!_api->tab_capture_page)
		return RI_UNSUPPORTED;
	if (!completion)
		return RI_INVALID_ARGUMENT;
	_captureHandlers[@(request)] = [completion copy];
	_captureTabs[@(request)] = @(tab);
	ri_status status =
		_api->tab_capture_page(tab, request, options, RIReceiveCapture, (__bridge void *)self);
	if (status != RI_OK) {
		[_captureHandlers removeObjectForKey:@(request)];
		[_captureTabs removeObjectForKey:@(request)];
	}
	return status;
}
- (ri_status)cancelCaptureForTab:(ri_handle)tab request:(uint64_t)request {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_cancel_capture) + sizeof(_api->tab_cancel_capture) ||
		!_api->tab_cancel_capture)
		return RI_UNSUPPORTED;
	ri_status status = _api->tab_cancel_capture(tab, request);
	if (status == RI_OK) {
		if (request == 0) {
			for (NSNumber *reqKey in _captureTabs.allKeys) {
				if ([_captureTabs[reqKey] unsignedLongLongValue] == tab) {
					[_captureTabs removeObjectForKey:reqKey];
					[_captureHandlers removeObjectForKey:reqKey];
				}
			}
		} else {
			[_captureTabs removeObjectForKey:@(request)];
			[_captureHandlers removeObjectForKey:@(request)];
		}
	}
	return status;
}
- (ri_status)deleteProfileData:(NSString *)key {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, profile_delete_data) + sizeof(_api->profile_delete_data) ||
		!_api->profile_delete_data)
		return RI_UNSUPPORTED;
	return _api->profile_delete_data(key.UTF8String);
}
- (ri_status)exitFullscreenForTab:(ri_handle)tab {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_exit_fullscreen) + sizeof(_api->tab_exit_fullscreen) ||
		!_api->tab_exit_fullscreen)
		return RI_UNSUPPORTED;
	return _api->tab_exit_fullscreen(tab);
}
- (ri_status)themeColorForTab:(ri_handle)tab
					 outColor:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outColor {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_get_theme_color) + sizeof(_api->tab_get_theme_color) ||
		!_api->tab_get_theme_color)
		return RI_UNSUPPORTED;
	if (!outColor)
		return _api->tab_get_theme_color(tab, NULL);
	ri_theme_color color = {};
	color.struct_size = sizeof(color);
	ri_status status = _api->tab_get_theme_color(tab, &color);
	if (status == RI_OK)
		*outColor = RIThemeColorDict(&color);
	return status;
}
- (ri_status)respondPermission:(uint64_t)requestID decision:(ri_permission_decision)decision {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->tab_respond_permission)
		return RI_UNSUPPORTED;
	return _api->tab_respond_permission(requestID, decision);
}
- (ri_status)sitePermissionForProfile:(ri_handle)profile
							   origin:(NSString *)origin
								 type:(ri_permission_type)type
						   outSetting:(ri_site_permission_setting *)outSetting {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_get_site_permission) +
								sizeof(_api->profile_get_site_permission) ||
		!_api->profile_get_site_permission)
		return RI_UNSUPPORTED;
	return _api->profile_get_site_permission(profile, origin.UTF8String, type, outSetting);
}
- (ri_status)setSitePermissionForProfile:(ri_handle)profile
								  origin:(NSString *)origin
									type:(ri_permission_type)type
								 setting:(ri_site_permission_setting)setting {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_set_site_permission) +
								sizeof(_api->profile_set_site_permission) ||
		!_api->profile_set_site_permission)
		return RI_UNSUPPORTED;
	return _api->profile_set_site_permission(profile, origin.UTF8String, type, setting);
}
- (ri_status)openOmnibarInProfile:(ri_handle)profile
						  handler:(RIOmnibarHandler)handler
					   outSession:(ri_handle *)outSession {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->omnibar_open)
		return RI_UNSUPPORTED;
	if (!handler || !outSession)
		return RI_INVALID_ARGUMENT;
	ri_handle session = 0;
	ri_status status =
		_api->omnibar_open(profile, RIReceiveOmnibar, (__bridge void *)self, &session);
	if (status == RI_OK) {
		_omnibarHandlers[@(session)] = [handler copy];
		*outSession = session;
	}
	return status;
}
- (ri_status)queryOmnibar:(ri_handle)session
				  request:(uint64_t)request
					 text:(NSString *)text
				activeTab:(ri_handle)activeTab {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->omnibar_query)
		return RI_UNSUPPORTED;
	const char *utf8 = text.UTF8String;
	return _api->omnibar_query(session, request, utf8, utf8 ? strlen(utf8) : 0, activeTab);
}
- (ri_status)acceptOmnibar:(ri_handle)session
				generation:(uint64_t)generation
				 candidate:(uint64_t)candidate
				 targetTab:(ri_handle)targetTab
					outTab:(ri_handle *)outTab {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->omnibar_accept)
		return RI_UNSUPPORTED;
	return _api->omnibar_accept(session, generation, candidate, targetTab, outTab);
}
- (ri_status)closeOmnibar:(ri_handle)session {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->omnibar_close)
		return RI_UNSUPPORTED;
	[_omnibarHandlers removeObjectForKey:@(session)];
	return _api->omnibar_close(session);
}
- (ri_status)executeContextMenuForTab:(ri_handle)tab
							requestID:(uint64_t)requestID
							   action:(ri_context_menu_action)action
					 dynamicCommandID:(int32_t)dynamicCommandID
							   outTab:(nullable ri_handle *)outTab {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->tab_context_menu_execute)
		return RI_UNSUPPORTED;
	return _api->tab_context_menu_execute(tab, requestID, action, dynamicCommandID, outTab);
}
- (ri_status)dismissContextMenuForTab:(ri_handle)tab requestID:(uint64_t)requestID {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->tab_context_menu_dismiss)
		return RI_UNSUPPORTED;
	return _api->tab_context_menu_dismiss(tab, requestID);
}
- (ri_status)securityInfoForTab:(ri_handle)tab
						outInfo:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outInfo {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_get_security_info) + sizeof(_api->tab_get_security_info) ||
		!_api->tab_get_security_info)
		return RI_UNSUPPORTED;
	NSDictionary *captured = nil;
	ri_status status = _api->tab_get_security_info(tab, RIReceiveSecurityInfo, &captured);
	if (outInfo)
		*outInfo = captured;
	return status;
}
- (ri_status)navigationStackForTab:(ri_handle)tab
						  outStack:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outStack {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_get_navigation_stack) +
								sizeof(_api->tab_get_navigation_stack) ||
		!_api->tab_get_navigation_stack)
		return RI_UNSUPPORTED;
	NSDictionary *captured = nil;
	ri_status status = _api->tab_get_navigation_stack(tab, RIReceiveNavigationStack, &captured);
	if (outStack)
		*outStack = captured;
	return status;
}
- (ri_status)goToNavigationIndex:(int32_t)index forTab:(ri_handle)tab {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_go_to_navigation_index) +
								sizeof(_api->tab_go_to_navigation_index) ||
		!_api->tab_go_to_navigation_index)
		return RI_UNSUPPORTED;
	return _api->tab_go_to_navigation_index(tab, index);
}
- (ri_status)setDockMenuProvider:(nullable RIDockMenuProvider)provider {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, set_dock_menu_callback) + sizeof(_api->set_dock_menu_callback) ||
		!_api->set_dock_menu_callback)
		return RI_UNSUPPORTED;
	_dockMenuProvider = [provider copy];
	if (_dockMenuProvider)
		return _api->set_dock_menu_callback(RIProvideDockMenu, (__bridge void *)self);
	return _api->set_dock_menu_callback(NULL, NULL);
}
- (ri_status)registerWindowInProfile:(ri_handle)profile
						nativeWindow:(nullable NSWindow *)window
						   outWindow:(ri_handle *)outWindow {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, window_register) + sizeof(_api->window_register) ||
		!_api->window_register)
		return RI_UNSUPPORTED;
	return _api->window_register(profile, window ? (__bridge void *)window : NULL, outWindow);
}
- (ri_status)unregisterWindow:(ri_handle)window {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, window_unregister) + sizeof(_api->window_unregister) ||
		!_api->window_unregister)
		return RI_UNSUPPORTED;
	return _api->window_unregister(window);
}
- (ri_status)setWindow:(ri_handle)window active:(BOOL)active {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, window_set_active) + sizeof(_api->window_set_active) ||
		!_api->window_set_active)
		return RI_UNSUPPORTED;
	return _api->window_set_active(window, active ? 1 : 0);
}
- (ri_status)syncTabs:(NSArray<NSNumber *> *)tabs
			activeTab:(ri_handle)activeTab
			forWindow:(ri_handle)window {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, window_sync_tabs) + sizeof(_api->window_sync_tabs) ||
		!_api->window_sync_tabs)
		return RI_UNSUPPORTED;
	std::vector<ri_handle> handles;
	handles.reserve(tabs.count);
	for (NSNumber *n in tabs)
		handles.push_back(n.unsignedLongLongValue);
	return _api->window_sync_tabs(window, handles.empty() ? NULL : handles.data(), handles.size(),
								  activeTab);
}
- (ri_status)isFocusedElementEditableForTab:(ri_handle)tab
								outEditable:(nullable BOOL *)outEditable {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_is_focused_element_editable) +
								sizeof(_api->tab_is_focused_element_editable) ||
		!_api->tab_is_focused_element_editable)
		return RI_UNSUPPORTED;
	if (!outEditable)
		return _api->tab_is_focused_element_editable(tab, NULL);
	int editable = 0;
	ri_status status = _api->tab_is_focused_element_editable(tab, &editable);
	if (status == RI_OK)
		*outEditable = (editable != 0);
	return status;
}
static void RIReceiveExtensionList(void *context, const ri_extension_list *list) {
	if (!context || !list || list->struct_size < sizeof(ri_extension_list))
		return;
	auto *out = static_cast<__strong NSArray<NSDictionary<NSString *, id> *> **>(context);
	NSMutableArray<NSDictionary<NSString *, id> *> *arr =
		[NSMutableArray arrayWithCapacity:list->count];
	for (size_t i = 0; i < list->count; ++i) {
		const ri_extension_info &item = list->items[i];
		NSString *iconB64 = @"";
		if (item.icon_png && item.icon_png_size > 0) {
			NSData *png = [NSData dataWithBytes:item.icon_png length:item.icon_png_size];
			iconB64 = [png base64EncodedStringWithOptions:0];
		}
		[arr addObject:@{
			@"extension_id": RIString(item.extension_id),
			@"name": RIString(item.name),
			@"short_name": RIString(item.short_name),
			@"version": RIString(item.version),
			@"description": RIString(item.description),
			@"homepage_url": RIString(item.homepage_url),
			@"action_title": RIString(item.action_title),
			@"badge_text": RIString(item.badge_text),
			@"badge_text_color": @(item.badge_text_color),
			@"badge_background_color": @(item.badge_background_color),
			@"flags": @(item.flags),
			@"enabled": @((item.flags & RI_EXTENSION_FLAG_ENABLED) != 0),
			@"pinned": @((item.flags & RI_EXTENSION_FLAG_PINNED) != 0),
			@"can_pin": @((item.flags & RI_EXTENSION_FLAG_CAN_PIN) != 0),
			@"from_webstore": @((item.flags & RI_EXTENSION_FLAG_FROM_WEBSTORE) != 0),
			@"unpacked": @((item.flags & RI_EXTENSION_FLAG_UNPACKED) != 0),
			@"has_options_page": @((item.flags & RI_EXTENSION_FLAG_HAS_OPTIONS_PAGE) != 0),
			@"has_popup": @((item.flags & RI_EXTENSION_FLAG_HAS_POPUP) != 0),
			@"action_enabled": @((item.flags & RI_EXTENSION_FLAG_ACTION_ENABLED) != 0),
			@"wants_to_run": @((item.flags & RI_EXTENSION_FLAG_WANTS_TO_RUN) != 0),
			@"pinned_index": @(item.pinned_index),
			@"site_access": @(item.site_access),
			@"icon_png_size": @(item.icon_png_size),
			@"icon_png_base64": iconB64
		}];
	}
	*out = arr;
}
static void RIReceiveExtensionActionMenu(void *context, const ri_extension_action_menu *menu) {
	if (!context || !menu || menu->struct_size < sizeof(ri_extension_action_menu))
		return;
	auto *out = static_cast<__strong NSDictionary<NSString *, id> **>(context);
	*out = @{
		@"request_id": @(menu->request_id),
		@"extension_id": RIString(menu->extension_id),
		@"items": RIMenuItemsArray(menu->items, menu->item_count)
	};
}
static void RIReceiveExtensionCommands(void *context, const ri_extension_command_list *list) {
	if (!context || !list || list->struct_size < sizeof(ri_extension_command_list))
		return;
	auto *out = static_cast<__strong NSArray<NSDictionary<NSString *, id> *> **>(context);
	NSMutableArray<NSDictionary<NSString *, id> *> *arr =
		[NSMutableArray arrayWithCapacity:list->count];
	for (size_t i = 0; i < list->count; ++i) {
		const ri_extension_command &c = list->items[i];
		[arr addObject:@{
			@"extension_id": RIString(c.extension_id),
			@"command_name": RIString(c.command_name),
			@"description": RIString(c.description),
			@"shortcut": RIString(c.shortcut),
			@"is_active": @(c.is_active != 0),
			@"is_global": @(c.is_global != 0),
			@"is_action_command": @(c.is_action_command != 0),
			@"key_code": @(c.key_code),
			@"modifiers": @(c.modifiers)
		}];
	}
	*out = arr;
}
- (ri_status)listExtensionsForProfile:(ri_handle)profile
								  tab:(ri_handle)tab
							  outList:
								  (NSArray<NSDictionary<NSString *, id> *> *_Nullable *_Nullable)
									  outList {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, profile_list_extensions) + sizeof(_api->profile_list_extensions) ||
		!_api->profile_list_extensions)
		return RI_UNSUPPORTED;
	NSArray<NSDictionary<NSString *, id> *> *captured = nil;
	ri_status status =
		_api->profile_list_extensions(profile, tab, RIReceiveExtensionList, &captured);
	if (outList)
		*outList = captured;
	return status;
}
- (ri_status)setExtension:(NSString *)extensionID
				   pinned:(BOOL)pinned
			   forProfile:(ri_handle)profile {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_set_extension_pinned) +
								sizeof(_api->profile_set_extension_pinned) ||
		!_api->profile_set_extension_pinned)
		return RI_UNSUPPORTED;
	return _api->profile_set_extension_pinned(profile, extensionID.UTF8String, pinned ? 1 : 0);
}
- (ri_status)movePinnedExtension:(NSString *)extensionID
						 toIndex:(size_t)targetIndex
					  forProfile:(ri_handle)profile {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_move_pinned_extension) +
								sizeof(_api->profile_move_pinned_extension) ||
		!_api->profile_move_pinned_extension)
		return RI_UNSUPPORTED;
	return _api->profile_move_pinned_extension(profile, extensionID.UTF8String, targetIndex);
}
- (ri_status)setExtension:(NSString *)extensionID
				  enabled:(BOOL)enabled
			   forProfile:(ri_handle)profile {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_set_extension_enabled) +
								sizeof(_api->profile_set_extension_enabled) ||
		!_api->profile_set_extension_enabled)
		return RI_UNSUPPORTED;
	return _api->profile_set_extension_enabled(profile, extensionID.UTF8String, enabled ? 1 : 0);
}
- (ri_status)uninstallExtension:(NSString *)extensionID
					 showPrompt:(BOOL)showPrompt
					 forProfile:(ri_handle)profile {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_uninstall_extension) +
								sizeof(_api->profile_uninstall_extension) ||
		!_api->profile_uninstall_extension)
		return RI_UNSUPPORTED;
	return _api->profile_uninstall_extension(profile, extensionID.UTF8String, showPrompt ? 1 : 0);
}
- (ri_status)installUnpackedExtensionAtPath:(NSString *)directoryPath
								 forProfile:(ri_handle)profile {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_install_unpacked_extension) +
								sizeof(_api->profile_install_unpacked_extension) ||
		!_api->profile_install_unpacked_extension)
		return RI_UNSUPPORTED;
	return _api->profile_install_unpacked_extension(profile, directoryPath.UTF8String);
}
- (ri_status)installCrxExtensionAtPath:(NSString *)crxPath forProfile:(ri_handle)profile {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_install_crx_extension) +
								sizeof(_api->profile_install_crx_extension) ||
		!_api->profile_install_crx_extension)
		return RI_UNSUPPORTED;
	return _api->profile_install_crx_extension(profile, crxPath.UTF8String);
}
- (ri_status)invokeExtensionAction:(NSString *)extensionID
							forTab:(ri_handle)tab
						  outPopup:(ri_handle *)outPopup {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_invoke_extension_action) +
								sizeof(_api->tab_invoke_extension_action) ||
		!_api->tab_invoke_extension_action)
		return RI_UNSUPPORTED;
	return _api->tab_invoke_extension_action(tab, extensionID.UTF8String, outPopup);
}
- (ri_status)attachExtensionPopup:(ri_handle)popup toView:(nullable NSView *)view {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, extension_popup_attach) + sizeof(_api->extension_popup_attach) ||
		!_api->extension_popup_attach)
		return RI_UNSUPPORTED;
	return _api->extension_popup_attach(popup, view ? (__bridge void *)view : NULL);
}
- (ri_status)detachExtensionPopup:(ri_handle)popup {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, extension_popup_detach) + sizeof(_api->extension_popup_detach) ||
		!_api->extension_popup_detach)
		return RI_UNSUPPORTED;
	return _api->extension_popup_detach(popup);
}
- (ri_status)focusExtensionPopup:(ri_handle)popup {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, extension_popup_focus) + sizeof(_api->extension_popup_focus) ||
		!_api->extension_popup_focus)
		return RI_UNSUPPORTED;
	return _api->extension_popup_focus(popup);
}
- (ri_status)closeExtensionPopup:(ri_handle)popup {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, extension_popup_close) + sizeof(_api->extension_popup_close) ||
		!_api->extension_popup_close)
		return RI_UNSUPPORTED;
	return _api->extension_popup_close(popup);
}
- (ri_status)inspectExtensionPopup:(ri_handle)popup {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, extension_popup_inspect) + sizeof(_api->extension_popup_inspect) ||
		!_api->extension_popup_inspect)
		return RI_UNSUPPORTED;
	return _api->extension_popup_inspect(popup);
}
- (ri_status)queryExtensionActionMenu:(NSString *)extensionID
							   forTab:(ri_handle)tab
							  outMenu:(NSDictionary<NSString *, id> *_Nullable *_Nullable)outMenu {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_query_extension_action_menu) +
								sizeof(_api->tab_query_extension_action_menu) ||
		!_api->tab_query_extension_action_menu)
		return RI_UNSUPPORTED;
	NSDictionary<NSString *, id> *captured = nil;
	ri_status status = _api->tab_query_extension_action_menu(
		tab, extensionID.UTF8String, RIReceiveExtensionActionMenu, &captured);
	if (outMenu)
		*outMenu = captured;
	return status;
}
- (ri_status)executeExtensionActionMenu:(uint64_t)requestID commandID:(int32_t)commandID {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, extension_action_menu_execute) +
								sizeof(_api->extension_action_menu_execute) ||
		!_api->extension_action_menu_execute)
		return RI_UNSUPPORTED;
	return _api->extension_action_menu_execute(requestID, commandID);
}
- (ri_status)dismissExtensionActionMenu:(uint64_t)requestID {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, extension_action_menu_dismiss) +
								sizeof(_api->extension_action_menu_dismiss) ||
		!_api->extension_action_menu_dismiss)
		return RI_UNSUPPORTED;
	return _api->extension_action_menu_dismiss(requestID);
}
- (ri_status)respondExtensionPrompt:(uint64_t)requestID
						   decision:(ri_extension_prompt_decision)decision {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, extension_respond_prompt) +
								sizeof(_api->extension_respond_prompt) ||
		!_api->extension_respond_prompt)
		return RI_UNSUPPORTED;
	return _api->extension_respond_prompt(requestID, decision);
}
- (ri_status)
	listExtensionCommandsForProfile:(ri_handle)profile
							outList:(NSArray<NSDictionary<NSString *, id> *> *_Nullable *_Nullable)
										outList {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_list_extension_commands) +
								sizeof(_api->profile_list_extension_commands) ||
		!_api->profile_list_extension_commands)
		return RI_UNSUPPORTED;
	NSArray<NSDictionary<NSString *, id> *> *captured = nil;
	ri_status status =
		_api->profile_list_extension_commands(profile, RIReceiveExtensionCommands, &captured);
	if (outList)
		*outList = captured;
	return status;
}
- (ri_status)dispatchExtensionCommand:(NSString *)commandName
						  extensionID:(NSString *)extensionID
						   forProfile:(ri_handle)profile
							   window:(ri_handle)window {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_dispatch_extension_command) +
								sizeof(_api->profile_dispatch_extension_command) ||
		!_api->profile_dispatch_extension_command)
		return RI_UNSUPPORTED;
	return _api->profile_dispatch_extension_command(profile, window, extensionID.UTF8String,
													commandName.UTF8String);
}
- (ri_status)dispatchExtensionAcceleratorKeyCode:(int32_t)keyCode
									   modifiers:(uint32_t)modifiers
									  forProfile:(ri_handle)profile
										  window:(ri_handle)window
									  outHandled:(nullable BOOL *)outHandled {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_dispatch_extension_accelerator) +
								sizeof(_api->profile_dispatch_extension_accelerator) ||
		!_api->profile_dispatch_extension_accelerator)
		return RI_UNSUPPORTED;
	if (!outHandled)
		return _api->profile_dispatch_extension_accelerator(profile, window, keyCode, modifiers,
															NULL);
	int handled = 0;
	ri_status status =
		_api->profile_dispatch_extension_accelerator(profile, window, keyCode, modifiers, &handled);
	if (status == RI_OK)
		*outHandled = (handled != 0);
	return status;
}
- (ri_status)openFaviconInProfile:(ri_handle)profile
						  handler:(RIFaviconHandler)handler
					   outSession:(ri_handle *)outSession {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->favicon_open)
		return RI_UNSUPPORTED;
	if (!handler || !outSession)
		return RI_INVALID_ARGUMENT;
	ri_handle session = 0;
	ri_status status =
		_api->favicon_open(profile, RIReceiveFavicon, (__bridge void *)self, &session);
	if (status == RI_OK) {
		_faviconHandlers[@(session)] = [handler copy];
		*outSession = session;
	}
	return status;
}
- (ri_status)queryFavicon:(ri_handle)session request:(uint64_t)request pageURL:(NSString *)pageURL {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->favicon_query)
		return RI_UNSUPPORTED;
	return _api->favicon_query(session, request, pageURL.UTF8String);
}
- (ri_status)closeFavicon:(ri_handle)session {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->favicon_close)
		return RI_UNSUPPORTED;
	[_faviconHandlers removeObjectForKey:@(session)];
	return _api->favicon_close(session);
}
- (ri_status)openHistoryInProfile:(ri_handle)profile
						  handler:(RIHistoryHandler)handler
					   outSession:(ri_handle *)outSession {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->history_open)
		return RI_UNSUPPORTED;
	if (!handler || !outSession)
		return RI_INVALID_ARGUMENT;
	ri_handle session = 0;
	ri_status status =
		_api->history_open(profile, RIReceiveHistory, (__bridge void *)self, &session);
	if (status == RI_OK) {
		_historyHandlers[@(session)] = [handler copy];
		*outSession = session;
	}
	return status;
}
- (ri_status)queryHistory:(ri_handle)session
				  request:(uint64_t)request
					query:(nullable NSString *)query
				endTimeUs:(int64_t)endTimeUs
				 maxCount:(uint32_t)maxCount {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->history_query)
		return RI_UNSUPPORTED;
	return _api->history_query(session, request, query ? query.UTF8String : NULL, endTimeUs,
							   maxCount);
}
- (ri_status)closeHistory:(ri_handle)session {
	if (!_api)
		return RI_NOT_READY;
	if (!_api->history_close)
		return RI_UNSUPPORTED;
	[_historyHandlers removeObjectForKey:@(session)];
	return _api->history_close(session);
}
- (ri_status)importHistory:(const ri_import_history_entry *_Nullable)entries
					 count:(size_t)count
				forProfile:(ri_handle)profile
				   request:(uint64_t)request
				completion:(RIImportHandler)completion {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, profile_import_history) + sizeof(_api->profile_import_history) ||
		!_api->profile_import_history)
		return RI_UNSUPPORTED;
	if (!completion)
		return RI_INVALID_ARGUMENT;
	_importHandlers[@(request)] = [completion copy];
	ri_status status = _api->profile_import_history(profile, request, entries, count,
													RIReceiveImport, (__bridge void *)self);
	if (status != RI_OK)
		[_importHandlers removeObjectForKey:@(request)];
	return status;
}
- (ri_status)importFavicons:(const ri_import_favicon_entry *_Nullable)entries
					  count:(size_t)count
				 forProfile:(ri_handle)profile
					request:(uint64_t)request
				 completion:(RIImportHandler)completion {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, profile_import_favicons) + sizeof(_api->profile_import_favicons) ||
		!_api->profile_import_favicons)
		return RI_UNSUPPORTED;
	if (!completion)
		return RI_INVALID_ARGUMENT;
	_importHandlers[@(request)] = [completion copy];
	ri_status status = _api->profile_import_favicons(profile, request, entries, count,
													 RIReceiveImport, (__bridge void *)self);
	if (status != RI_OK)
		[_importHandlers removeObjectForKey:@(request)];
	return status;
}
- (ri_status)importExtensions:(const ri_import_extension_entry *_Nullable)entries
						count:(size_t)count
				   forProfile:(ri_handle)profile
					  request:(uint64_t)request
				   completion:(RIImportHandler)completion {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_import_extensions) +
								sizeof(_api->profile_import_extensions) ||
		!_api->profile_import_extensions)
		return RI_UNSUPPORTED;
	if (!completion)
		return RI_INVALID_ARGUMENT;
	_importHandlers[@(request)] = [completion copy];
	ri_status status = _api->profile_import_extensions(profile, request, entries, count,
													   RIReceiveImport, (__bridge void *)self);
	if (status != RI_OK)
		[_importHandlers removeObjectForKey:@(request)];
	return status;
}
- (ri_status)importPasswords:(const ri_import_password_entry *_Nullable)entries
					   count:(size_t)count
				  forProfile:(ri_handle)profile
					 request:(uint64_t)request
				  completion:(RIImportHandler)completion {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_import_passwords) +
								sizeof(_api->profile_import_passwords) ||
		!_api->profile_import_passwords)
		return RI_UNSUPPORTED;
	if (!completion)
		return RI_INVALID_ARGUMENT;
	_importHandlers[@(request)] = [completion copy];
	ri_status status = _api->profile_import_passwords(profile, request, entries, count,
													  RIReceiveImport, (__bridge void *)self);
	if (status != RI_OK)
		[_importHandlers removeObjectForKey:@(request)];
	return status;
}
- (ri_status)importCookies:(const ri_import_cookie_entry *_Nullable)entries
					 count:(size_t)count
				forProfile:(ri_handle)profile
				   request:(uint64_t)request
				completion:(RIImportHandler)completion {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, profile_import_cookies) + sizeof(_api->profile_import_cookies) ||
		!_api->profile_import_cookies)
		return RI_UNSUPPORTED;
	if (!completion)
		return RI_INVALID_ARGUMENT;
	_importHandlers[@(request)] = [completion copy];
	ri_status status = _api->profile_import_cookies(profile, request, entries, count,
													RIReceiveImport, (__bridge void *)self);
	if (status != RI_OK)
		[_importHandlers removeObjectForKey:@(request)];
	return status;
}
- (ri_status)importSearchEngines:(const ri_import_search_engine_entry *_Nullable)entries
						   count:(size_t)count
					  forProfile:(ri_handle)profile
						 request:(uint64_t)request
					  completion:(RIImportHandler)completion {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_import_search_engines) +
								sizeof(_api->profile_import_search_engines) ||
		!_api->profile_import_search_engines)
		return RI_UNSUPPORTED;
	if (!completion)
		return RI_INVALID_ARGUMENT;
	_importHandlers[@(request)] = [completion copy];
	ri_status status = _api->profile_import_search_engines(profile, request, entries, count,
														   RIReceiveImport, (__bridge void *)self);
	if (status != RI_OK)
		[_importHandlers removeObjectForKey:@(request)];
	return status;
}
- (ri_status)importAutofillAddresses:(const ri_import_autofill_address *_Nullable)addresses
						addressCount:(size_t)addressCount
							   cards:(const ri_import_autofill_card *_Nullable)cards
						   cardCount:(size_t)cardCount
						  forProfile:(ri_handle)profile
							 request:(uint64_t)request
						  completion:(RIImportHandler)completion {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, profile_import_autofill) + sizeof(_api->profile_import_autofill) ||
		!_api->profile_import_autofill)
		return RI_UNSUPPORTED;
	if (!completion)
		return RI_INVALID_ARGUMENT;
	_importHandlers[@(request)] = [completion copy];
	ri_status status =
		_api->profile_import_autofill(profile, request, addresses, addressCount, cards, cardCount,
									  RIReceiveImport, (__bridge void *)self);
	if (status != RI_OK)
		[_importHandlers removeObjectForKey:@(request)];
	return status;
}
- (ri_status)respondAuth:(uint64_t)requestID
				  accept:(BOOL)accept
				username:(nullable NSString *)username
				password:(nullable NSString *)password {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_respond_auth) + sizeof(_api->tab_respond_auth) ||
		!_api->tab_respond_auth)
		return RI_UNSUPPORTED;
	return _api->tab_respond_auth(requestID, accept ? 1 : 0, username.UTF8String,
								  password.UTF8String);
}
- (ri_status)respondJsDialog:(uint64_t)requestID
					  accept:(BOOL)accept
				  promptText:(nullable NSString *)promptText {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_respond_js_dialog) + sizeof(_api->tab_respond_js_dialog) ||
		!_api->tab_respond_js_dialog)
		return RI_UNSUPPORTED;
	return _api->tab_respond_js_dialog(requestID, accept ? 1 : 0, promptText.UTF8String);
}
- (ri_status)needBeforeUnloadForTab:(ri_handle)tab outNeeded:(nullable BOOL *)outNeeded {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size <
			offsetof(ri_api_v2, tab_need_beforeunload) + sizeof(_api->tab_need_beforeunload) ||
		!_api->tab_need_beforeunload)
		return RI_UNSUPPORTED;
	int32_t needed = 0;
	ri_status status = _api->tab_need_beforeunload(tab, &needed);
	if (status == RI_OK && outNeeded)
		*outNeeded = needed != 0;
	return status;
}
- (ri_status)dispatchBeforeUnloadForTab:(ri_handle)tab autoCancel:(BOOL)autoCancel {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_dispatch_beforeunload) +
								sizeof(_api->tab_dispatch_beforeunload) ||
		!_api->tab_dispatch_beforeunload)
		return RI_UNSUPPORTED;
	return _api->tab_dispatch_beforeunload(tab, autoCancel ? 1 : 0);
}
- (ri_status)respondColorChooser:(uint64_t)requestID
						  accept:(BOOL)accept
							   r:(uint8_t)r
							   g:(uint8_t)g
							   b:(uint8_t)b
							   a:(uint8_t)a {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_respond_color_chooser) +
								sizeof(_api->tab_respond_color_chooser) ||
		!_api->tab_respond_color_chooser)
		return RI_UNSUPPORTED;
	return _api->tab_respond_color_chooser(requestID, accept ? 1 : 0, r, g, b, a);
}
- (ri_status)isPictureInPictureForTab:(ri_handle)tab outIsPip:(nullable BOOL *)outIsPip {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_is_picture_in_picture) +
								sizeof(_api->tab_is_picture_in_picture) ||
		!_api->tab_is_picture_in_picture)
		return RI_UNSUPPORTED;
	int32_t isPip = 0;
	ri_status status = _api->tab_is_picture_in_picture(tab, &isPip);
	if (status == RI_OK && outIsPip)
		*outIsPip = isPip != 0;
	return status;
}
- (ri_status)exitPictureInPictureForTab:(ri_handle)tab {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_exit_picture_in_picture) +
								sizeof(_api->tab_exit_picture_in_picture) ||
		!_api->tab_exit_picture_in_picture)
		return RI_UNSUPPORTED;
	return _api->tab_exit_picture_in_picture(tab);
}
- (ri_status)savePageForTab:(ri_handle)tab
			   mainFilePath:(NSString *)mainFilePath
			   resourcesDir:(nullable NSString *)resourcesDir
				   saveType:(ri_save_page_type)saveType {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_save_page) + sizeof(_api->tab_save_page) ||
		!_api->tab_save_page)
		return RI_UNSUPPORTED;
	return _api->tab_save_page(tab, mainFilePath.UTF8String, resourcesDir.UTF8String, saveType);
}
- (ri_status)getDownloadPrefsForProfile:(ri_handle)profile
								 outDir:(NSString *_Nullable *_Nullable)outDir
							  outPrompt:(nullable BOOL *)outPrompt {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_get_download_prefs) +
								sizeof(_api->profile_get_download_prefs) ||
		!_api->profile_get_download_prefs)
		return RI_UNSUPPORTED;
	size_t required = 0;
	int32_t prompt = 0;
	ri_status status = _api->profile_get_download_prefs(profile, NULL, 0, &required, &prompt);
	if (status != RI_OK)
		return status;
	if (outDir) {
		std::vector<char> buffer(required + 1, '\0');
		status = _api->profile_get_download_prefs(profile, buffer.data(), buffer.size(), &required,
												  &prompt);
		if (status != RI_OK)
			return status;
		*outDir = [NSString stringWithUTF8String:buffer.data()] ?: @"";
	}
	if (outPrompt)
		*outPrompt = prompt != 0;
	return RI_OK;
}
- (ri_status)setDownloadPrefsForProfile:(ri_handle)profile
							downloadDir:(nullable NSString *)downloadDir
					  promptForDownload:(int32_t)promptForDownload {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, profile_set_download_prefs) +
								sizeof(_api->profile_set_download_prefs) ||
		!_api->profile_set_download_prefs)
		return RI_UNSUPPORTED;
	return _api->profile_set_download_prefs(profile, downloadDir.UTF8String, promptForDownload);
}
- (ri_status)respondPasswordPrompt:(uint64_t)requestID
						  decision:(ri_password_prompt_decision)decision
					editedUsername:(nullable NSString *)editedUsername {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_respond_password_prompt) +
								sizeof(_api->tab_respond_password_prompt) ||
		!_api->tab_respond_password_prompt)
		return RI_UNSUPPORTED;
	return _api->tab_respond_password_prompt(requestID, decision, editedUsername.UTF8String);
}
- (ri_status)respondAutofillPrompt:(uint64_t)requestID
						  decision:(ri_autofill_prompt_decision)decision {
	if (!_api)
		return RI_NOT_READY;
	if (_api->struct_size < offsetof(ri_api_v2, tab_respond_autofill_prompt) +
								sizeof(_api->tab_respond_autofill_prompt) ||
		!_api->tab_respond_autofill_prompt)
		return RI_UNSUPPORTED;
	return _api->tab_respond_autofill_prompt(requestID, decision);
}
- (void)quit {
	if (_api)
		_api->request_quit();
}
- (void)stopEvents {
	if (_api)
		_api->set_event_callback(NULL, NULL);
	self.eventHandler = nil;
}
- (void)invalidate {
	RILiveBrowsers().erase((__bridge const void *)self);
	if (_api &&
		_api->struct_size >=
			offsetof(ri_api_v2, tab_cancel_capture) + sizeof(_api->tab_cancel_capture) &&
		_api->tab_cancel_capture) {
		for (NSNumber *reqKey in _captureTabs.allKeys) {
			ri_handle tab = [_captureTabs[reqKey] unsignedLongLongValue];
			_api->tab_cancel_capture(tab, reqKey.unsignedLongLongValue);
		}
	}
	if (_api &&
		_api->struct_size >=
			offsetof(ri_api_v2, set_dock_menu_callback) + sizeof(_api->set_dock_menu_callback) &&
		_api->set_dock_menu_callback) {
		_api->set_dock_menu_callback(NULL, NULL);
	}
	_dockMenuProvider = nil;
	[self stopEvents];
	[_captureHandlers removeAllObjects];
	[_captureTabs removeAllObjects];
	[_omnibarHandlers removeAllObjects];
	[_faviconHandlers removeAllObjects];
	[_historyHandlers removeAllObjects];
	[_importHandlers removeAllObjects];
	_api = nullptr;
}
- (void)dealloc {
	[self invalidate];
}
@end
