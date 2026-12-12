#include "riarc/sdk/chromium/ri_platform.h"

#include "chrome/app/chrome_command_ids.h"
#include "components/input/native_web_keyboard_event.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#import <AppKit/AppKit.h>

extern "C" int ChromeMain(int argc, const char **argv);

namespace riarc::platform {

bool IsMainUIThread() {
	return [NSThread isMainThread];
}

void AttachWebContentsView(content::WebContents *contents, void *parent_view) {
	NSView *view = contents->GetNativeView().GetNativeNSView();
	[view removeFromSuperview];
	if (parent_view) {
		NSView *container = (__bridge NSView *)parent_view;
		view.frame = container.bounds;
		view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
		[container addSubview:view];
		// initially_hidden hides the outer Cocoa view as well as the renderer.
		// WasShown() alone does not undo that NSView hidden state.
		view.hidden = NO;
		contents->WasShown();
	} else {
		view.hidden = YES;
		contents->WasHidden();
	}
}

void DetachWebContentsView(content::WebContents *contents) {
	[contents->GetNativeView().GetNativeNSView() removeFromSuperview];
}

void SetWebContentsViewVisible(content::WebContents *contents, bool visible) {
	contents->GetNativeView().GetNativeNSView().hidden = !visible;
	if (visible)
		contents->WasShown();
	else
		contents->WasHidden();
}

bool IsWebContentsViewAttached(content::WebContents *contents) {
	NSView *web_view = contents->GetNativeView().GetNativeNSView();
	return web_view != nil && web_view.window != nil;
}

void ResignFocusWebContentsView(content::WebContents *contents) {
	NSView *web_view = contents->GetNativeView().GetNativeNSView();
	if (!web_view || !web_view.window)
		return;
	NSResponder *responder = web_view.window.firstResponder;
	if (responder == web_view || ([responder isKindOfClass:[NSView class]] &&
								  [(NSView *)responder isDescendantOf:web_view])) {
		[web_view.window makeFirstResponder:nil];
	}
}

void WriteClipboardText(const std::string &text) {
	if (text.empty())
		return;
	NSPasteboard *pasteboard = [NSPasteboard generalPasteboard];
	[pasteboard clearContents];
	[pasteboard setString:[NSString stringWithUTF8String:text.c_str()]
				  forType:NSPasteboardTypeString];
}

bool CanLookUpSelection(content::RenderFrameHost *rfh) {
	return rfh && rfh->GetView() != nullptr;
}

void LookUpSelection(content::RenderFrameHost *rfh) {
	if (auto *view = rfh ? rfh->GetView() : nullptr)
		view->ShowDefinitionForSelection();
}

bool HandleUnhandledKeyboardEvent(content::WebContents *contents,
								  const input::NativeWebKeyboardEvent &event) {
	if (event.skip_if_unhandled || !event.os_event ||
		event.os_event.Get().type != NSEventTypeKeyDown) {
		return false;
	}
	NSView *web_view = contents->GetNativeView().GetNativeNSView();
	if (!web_view || web_view.window != [NSApp keyWindow]) {
		return false;
	}
	NSEvent *os_event = event.os_event.Get();
	if ([[NSApp mainMenu] performKeyEquivalent:os_event]) {
		return true;
	}
	NSEventModifierFlags relevant_modifiers =
		os_event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl |
								  NSEventModifierFlagOption | NSEventModifierFlagShift);
	if (os_event.keyCode == 53 && relevant_modifiers == 0) {
		[web_view.window cancelOperation:nil];
		return true;
	}
	return false;
}

void EnsureBookmarksMenuPlaceholder() {
	NSMenu *main_menu = [NSApp mainMenu];
	if (!main_menu)
		return;
	NSMenuItem *existing = [main_menu itemWithTag:IDC_BOOKMARKS_MENU];
	if (existing && existing.submenu)
		return;
	if (!existing) {
		NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:@"Bookmarks"
													  action:nil
											   keyEquivalent:@""];
		item.tag = IDC_BOOKMARKS_MENU;
		item.submenu = [[NSMenu alloc] initWithTitle:@"Bookmarks"];
		item.hidden = YES;
		[main_menu addItem:item];
	} else {
		existing.submenu = [[NSMenu alloc] initWithTitle:@"Bookmarks"];
	}
}

int RunEngineMain(int argc, const char *const *argv) {
	return ChromeMain(argc, const_cast<const char **>(argv));
}

} // namespace riarc::platform
