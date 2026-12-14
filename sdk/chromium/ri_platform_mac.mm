#include "riarc/sdk/chromium/ri_platform.h"

#include "base/apple/bridging.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "components/input/native_web_keyboard_event.h"
#include "content/public/browser/context_menu_params.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/web_contents.h"
#include "net/cert/x509_certificate.h"
#include "net/cert/x509_util_apple.h"
#include "third_party/blink/public/common/context_menu_data/edit_flags.h"
#include "third_party/blink/public/mojom/context_menu/context_menu.mojom.h"
#include "url/gurl.h"
#import <AppKit/AppKit.h>
#import <SecurityInterface/SFCertificatePanel.h>

extern "C" int ChromeMain(int argc, const char **argv);

@interface RIDevToolsMenuTarget : NSObject
@property(nonatomic) BOOL hasCustomAction;
@property(nonatomic) unsigned customAction;
@property(nonatomic) NSInteger editCommandTag;
@end

@interface RICertificateSheetDelegate : NSObject
+ (instancetype)sharedDelegate;
- (void)certificateSheetDidEnd:(NSWindow *)sheet
					returnCode:(NSInteger)returnCode
				   contextInfo:(void *)contextInfo;
@end

@implementation RICertificateSheetDelegate
+ (instancetype)sharedDelegate {
	static RICertificateSheetDelegate *delegate = nil;
	static dispatch_once_t once_token;
	dispatch_once(&once_token, ^{
		delegate = [[RICertificateSheetDelegate alloc] init];
	});
	return delegate;
}
- (void)certificateSheetDidEnd:(NSWindow *)sheet
					returnCode:(NSInteger)returnCode
				   contextInfo:(void *)contextInfo {
	(void)sheet;
	(void)returnCode;
	if (contextInfo) {
		SFCertificatePanel *panel = (__bridge_transfer SFCertificatePanel *)contextInfo;
		(void)panel;
	}
}
@end

@implementation RIDevToolsMenuTarget
@synthesize hasCustomAction = _hasCustomAction;
@synthesize customAction = _customAction;
@synthesize editCommandTag = _editCommandTag;
- (void)handleCustomItem:(NSMenuItem *)sender {
	self.hasCustomAction = YES;
	self.customAction = static_cast<unsigned>(sender.tag);
}
- (void)handleEditItem:(NSMenuItem *)sender {
	self.editCommandTag = sender.tag;
}
@end

namespace {

enum DevToolsEditTag : NSInteger {
	kEditTagUndo = 1,
	kEditTagRedo = 2,
	kEditTagCut = 3,
	kEditTagCopy = 4,
	kEditTagPaste = 5,
	kEditTagPasteAndMatchStyle = 6,
	kEditTagDelete = 7,
	kEditTagSelectAll = 8,
};

NSMenu *BuildCustomDevToolsMenu(const std::vector<blink::mojom::CustomContextMenuItemPtr> &items,
								RIDevToolsMenuTarget *target) {
	NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
	menu.autoenablesItems = NO;
	for (const auto &item : items) {
		if (!item)
			continue;
		switch (item->type) {
		case blink::mojom::CustomContextMenuItemType::kSeparator:
			[menu addItem:[NSMenuItem separatorItem]];
			break;
		case blink::mojom::CustomContextMenuItemType::kGroup: {
			NSString *title = base::SysUTF16ToNSString(item->label);
			if (title.length > 0) {
				NSMenuItem *header = [[NSMenuItem alloc] initWithTitle:title
																action:nil
														 keyEquivalent:@""];
				header.enabled = NO;
				[menu addItem:header];
			}
			break;
		}
		case blink::mojom::CustomContextMenuItemType::kSubMenu: {
			NSMenuItem *sub =
				[[NSMenuItem alloc] initWithTitle:base::SysUTF16ToNSString(item->label)
										   action:nil
									keyEquivalent:@""];
			sub.enabled = item->enabled;
			sub.submenu = BuildCustomDevToolsMenu(item->submenu, target);
			[menu addItem:sub];
			break;
		}
		case blink::mojom::CustomContextMenuItemType::kOption:
		case blink::mojom::CustomContextMenuItemType::kCheckableOption: {
			NSMenuItem *menu_item =
				[[NSMenuItem alloc] initWithTitle:base::SysUTF16ToNSString(item->label)
										   action:@selector(handleCustomItem:)
									keyEquivalent:@""];
			menu_item.target = target;
			menu_item.tag = item->action;
			menu_item.enabled = item->enabled;
			if (item->type == blink::mojom::CustomContextMenuItemType::kCheckableOption) {
				menu_item.state = item->checked ? NSControlStateValueOn : NSControlStateValueOff;
			}
			if (!item->tool_tip.empty()) {
				menu_item.toolTip = base::SysUTF16ToNSString(item->tool_tip);
			}
			[menu addItem:menu_item];
			break;
		}
		}
	}
	return menu;
}

void AddEditMenuItem(NSMenu *menu, NSString *title, DevToolsEditTag tag, BOOL enabled,
					 RIDevToolsMenuTarget *target) {
	NSMenuItem *item = [[NSMenuItem alloc] initWithTitle:title
												  action:@selector(handleEditItem:)
										   keyEquivalent:@""];
	item.target = target;
	item.tag = tag;
	item.enabled = enabled;
	[menu addItem:item];
}

} // namespace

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

void AttachWebContentsViewBelow(content::WebContents *contents,
								content::WebContents *above_contents) {
	if (!contents)
		return;
	NSView *view = contents->GetNativeView().GetNativeNSView();
	NSView *above_view = above_contents ? above_contents->GetNativeView().GetNativeNSView() : nil;
	NSView *container = above_view ? above_view.superview : nil;
	if (!container) {
		[view removeFromSuperview];
		view.hidden = YES;
		contents->WasHidden();
		return;
	}
	if (view.superview != container) {
		[view removeFromSuperview];
	}
	view.frame = container.bounds;
	view.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
	[container addSubview:view positioned:NSWindowBelow relativeTo:above_view];
	view.hidden = above_view.hidden;
	if (!above_view.hidden)
		contents->WasShown();
	else
		contents->WasHidden();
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

void *GetWebContentsParentView(content::WebContents *contents) {
	if (!contents)
		return nullptr;
	NSView *view = contents->GetNativeView().GetNativeNSView();
	return view && view.superview ? (__bridge void *)view.superview : nullptr;
}

bool IsWebContentsViewVisible(content::WebContents *contents) {
	if (!contents)
		return false;
	NSView *view = contents->GetNativeView().GetNativeNSView();
	return view != nil && !view.hidden;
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

void ShowCertificateViewer(content::WebContents *contents, net::X509Certificate *cert) {
	if (!cert)
		return;
	NSArray *cert_chain = base::apple::CFToNSOwnershipCast(
		net::x509_util::CreateSecCertificateArrayForX509Certificate(cert).release());
	if (!cert_chain)
		return;
	NSWindow *window = contents ? contents->GetNativeView().GetNativeNSView().window : nil;
	SFCertificatePanel *panel = [[SFCertificatePanel alloc] init];
	if (window) {
		[panel beginSheetForWindow:window
					 modalDelegate:[RICertificateSheetDelegate sharedDelegate]
					didEndSelector:@selector(certificateSheetDidEnd:returnCode:contextInfo:)
					   contextInfo:(__bridge_retained void *)panel
					  certificates:cert_chain
						 showGroup:YES];
	} else {
		[panel runModalForCertificates:cert_chain showGroup:YES];
	}
}

void ShowDevToolsContextMenu(content::WebContents *contents,
							 const content::ContextMenuParams &params) {
	if (!contents)
		return;
	base::WeakPtr<content::WebContents> weak_contents = contents->GetWeakPtr();
	bool showing_menu = false;
	GURL closed_link;
	base::ScopedClosureRunner notify_closed(base::BindOnce(
		[](base::WeakPtr<content::WebContents> wc, bool *showing, GURL *link) {
			if (!wc)
				return;
			if (*showing)
				wc->SetShowingContextMenu(false);
			wc->NotifyContextMenuClosed(*link);
		},
		weak_contents, &showing_menu, &closed_link));

	NSView *view = contents->GetNativeView().GetNativeNSView();
	if (!view || !view.window)
		return;

	RIDevToolsMenuTarget *target = [[RIDevToolsMenuTarget alloc] init];
	NSMenu *menu = nil;
	if (!params.custom_items.empty()) {
		menu = BuildCustomDevToolsMenu(params.custom_items, target);
	} else {
		menu = [[NSMenu alloc] initWithTitle:@""];
		menu.autoenablesItems = NO;
		const int flags = params.edit_flags;
		if (params.is_editable) {
			AddEditMenuItem(menu, @"Undo", kEditTagUndo,
							(flags & blink::ContextMenuDataEditFlags::kCanUndo) != 0, target);
			AddEditMenuItem(menu, @"Redo", kEditTagRedo,
							(flags & blink::ContextMenuDataEditFlags::kCanRedo) != 0, target);
			[menu addItem:[NSMenuItem separatorItem]];
			AddEditMenuItem(menu, @"Cut", kEditTagCut,
							(flags & blink::ContextMenuDataEditFlags::kCanCut) != 0, target);
			AddEditMenuItem(menu, @"Copy", kEditTagCopy,
							(flags & blink::ContextMenuDataEditFlags::kCanCopy) != 0, target);
			AddEditMenuItem(menu, @"Paste", kEditTagPaste,
							(flags & blink::ContextMenuDataEditFlags::kCanPaste) != 0, target);
			AddEditMenuItem(menu, @"Paste and Match Style", kEditTagPasteAndMatchStyle,
							(flags & blink::ContextMenuDataEditFlags::kCanPaste) != 0, target);
			AddEditMenuItem(menu, @"Delete", kEditTagDelete,
							(flags & blink::ContextMenuDataEditFlags::kCanDelete) != 0, target);
			[menu addItem:[NSMenuItem separatorItem]];
			AddEditMenuItem(menu, @"Select All", kEditTagSelectAll,
							(flags & blink::ContextMenuDataEditFlags::kCanSelectAll) != 0, target);
		} else if ((flags & blink::ContextMenuDataEditFlags::kCanCopy) != 0 ||
				   !params.selection_text.empty()) {
			AddEditMenuItem(menu, @"Copy", kEditTagCopy, YES, target);
		}
	}

	if (!menu || menu.numberOfItems == 0)
		return;

	const GURL link_followed = params.link_followed;
	showing_menu = true;
	contents->SetShowingContextMenu(true);
	const NSPoint location =
		NSMakePoint(params.x, view.isFlipped ? params.y : NSHeight(view.bounds) - params.y);
	const BOOL selected = [menu popUpMenuPositioningItem:nil atLocation:location inView:view];

	if (!weak_contents || !selected)
		return;

	if (target.hasCustomAction) {
		closed_link = link_followed;
		weak_contents->ExecuteCustomContextMenuCommand(target.customAction, link_followed);
	} else {
		switch (target.editCommandTag) {
		case kEditTagUndo:
			weak_contents->Undo();
			break;
		case kEditTagRedo:
			weak_contents->Redo();
			break;
		case kEditTagCut:
			weak_contents->Cut();
			break;
		case kEditTagCopy:
			weak_contents->Copy();
			break;
		case kEditTagPaste:
			weak_contents->Paste();
			break;
		case kEditTagPasteAndMatchStyle:
			weak_contents->PasteAndMatchStyle();
			break;
		case kEditTagDelete:
			weak_contents->Delete();
			break;
		case kEditTagSelectAll:
			weak_contents->SelectAll();
			break;
		default:
			break;
		}
	}
}

int RunEngineMain(int argc, const char *const *argv) {
	return ChromeMain(argc, const_cast<const char **>(argv));
}

} // namespace riarc::platform
