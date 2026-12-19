#include "riarc/sdk/chromium/ri_platform.h"

#include "base/apple/bridging.h"
#include "base/compiler_specific.h"
#include "base/containers/span.h"
#include "base/functional/bind.h"
#include "base/functional/callback_helpers.h"
#include "base/memory/weak_ptr.h"
#include "base/strings/sys_string_conversions.h"
#include "components/input/native_web_keyboard_event.h"
#include "content/public/browser/context_menu_params.h"
#include "content/public/browser/render_frame_host.h"
#include "content/public/browser/render_widget_host_view.h"
#include "content/public/browser/visibility.h"
#include "content/public/browser/web_contents.h"
#include "net/cert/x509_certificate.h"
#include "net/cert/x509_util_apple.h"
#include "third_party/blink/public/common/context_menu_data/edit_flags.h"
#include "third_party/blink/public/mojom/context_menu/context_menu.mojom.h"
#include "url/gurl.h"
#import <AppKit/AppKit.h>
#import <ImageIO/ImageIO.h>
#import <SecurityInterface/SFCertificatePanel.h>
#include <cstdlib>
#include <utility>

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

NSComparisonResult MoveSubviewToFront(__kindof NSView *a, __kindof NSView *b, void *context) {
	NSView *target = (__bridge NSView *)context;
	if (a == target && b != target)
		return NSOrderedDescending;
	if (b == target && a != target)
		return NSOrderedAscending;
	return NSOrderedSame;
}

struct PlaceSubviewBelowContext {
	NSView *__unsafe_unretained target;
	NSView *__unsafe_unretained above;
	NSUInteger above_index;
	NSArray<NSView *> *__unsafe_unretained original_subviews;
};

NSComparisonResult PlaceSubviewDirectlyBelow(__kindof NSView *a, __kindof NSView *b,
											 void *context) {
	const auto *ctx = static_cast<const PlaceSubviewBelowContext *>(context);
	const auto rank_of = [ctx](NSView *subview) -> std::pair<NSUInteger, int> {
		if (subview == ctx->target)
			return {ctx->above_index, 0};
		if (subview == ctx->above)
			return {ctx->above_index, 1};
		return {[ctx->original_subviews indexOfObjectIdenticalTo:subview], 0};
	};
	const auto rank_a = rank_of(a);
	const auto rank_b = rank_of(b);
	if (rank_a < rank_b)
		return NSOrderedAscending;
	if (rank_a > rank_b)
		return NSOrderedDescending;
	return NSOrderedSame;
}

} // namespace

namespace riarc::platform {

struct WeakNativeWindow::Impl {
	__weak NSWindow *window = nil;
};

WeakNativeWindow::WeakNativeWindow(void *native_window) : impl_(std::make_unique<Impl>()) {
	if (native_window) {
		id obj = (__bridge id)native_window;
		if ([obj isKindOfClass:[NSWindow class]]) {
			impl_->window = (NSWindow *)obj;
		}
	}
}

WeakNativeWindow::~WeakNativeWindow() = default;

bool WeakNativeWindow::QueryMetrics(NativeWindowMetrics *out) const {
	if (!out || !impl_)
		return false;
	NSWindow *window = impl_->window;
	if (!window)
		return false;
	const NSRect frame = window.frame;
	out->x = static_cast<int>(frame.origin.x);
	out->y = static_cast<int>(frame.origin.y);
	out->width = static_cast<int>(frame.size.width);
	out->height = static_cast<int>(frame.size.height);
	out->is_visible = window.visible;
	out->is_active = window.keyWindow || window.mainWindow;
	out->is_minimized = window.miniaturized;
	out->is_maximized = window.zoomed;
	out->is_fullscreen = (window.styleMask & NSWindowStyleMaskFullScreen) != 0;
	return true;
}

bool IsMainUIThread() {
	return [NSThread isMainThread];
}

void AttachWebContentsView(content::WebContents *contents, void *parent_view) {
	NSView *view = contents->GetNativeView().GetNativeNSView();
	if (parent_view) {
		NSView *container = (__bridge NSView *)parent_view;
		const NSAutoresizingMaskOptions mask = NSViewWidthSizable | NSViewHeightSizable;
		if (view.superview == container) {
			if (!NSEqualRects(view.frame, container.bounds))
				view.frame = container.bounds;
			if (view.autoresizingMask != mask)
				view.autoresizingMask = mask;
			if (container.subviews.lastObject != view) {
				[container sortSubviewsUsingFunction:&MoveSubviewToFront
											 context:(__bridge void *)view];
			}
		} else {
			if (view.superview != nil)
				[view removeFromSuperview];
			view.frame = container.bounds;
			view.autoresizingMask = mask;
			[container addSubview:view];
		}
		// initially_hidden hides the outer Cocoa view as well as the renderer.
		// WasShown() alone does not undo that NSView hidden state.
		if (view.hidden)
			view.hidden = NO;
		if (contents->GetVisibility() != content::Visibility::VISIBLE)
			contents->WasShown();
	} else {
		if (view.superview != nil)
			[view removeFromSuperview];
		if (!view.hidden)
			view.hidden = YES;
		if (contents->GetVisibility() != content::Visibility::HIDDEN)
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
		if (view.superview != nil)
			[view removeFromSuperview];
		SetWebContentsViewVisible(contents, false);
		return;
	}
	const NSAutoresizingMaskOptions mask = NSViewWidthSizable | NSViewHeightSizable;
	if (view.superview != container) {
		if (view.superview != nil)
			[view removeFromSuperview];
		view.frame = container.bounds;
		view.autoresizingMask = mask;
		[container addSubview:view positioned:NSWindowBelow relativeTo:above_view];
	} else {
		if (!NSEqualRects(view.frame, container.bounds))
			view.frame = container.bounds;
		if (view.autoresizingMask != mask)
			view.autoresizingMask = mask;
		NSArray<NSView *> *subviews = container.subviews;
		const NSUInteger view_index = [subviews indexOfObjectIdenticalTo:view];
		const NSUInteger above_index = [subviews indexOfObjectIdenticalTo:above_view];
		if (view_index != NSNotFound && above_index != NSNotFound && view != above_view &&
			view_index + 1 != above_index) {
			NSArray<NSView *> *snapshot = [subviews copy];
			PlaceSubviewBelowContext sort_context{view, above_view, above_index, snapshot};
			[container sortSubviewsUsingFunction:&PlaceSubviewDirectlyBelow context:&sort_context];
		}
	}
	const bool above_visible = !above_view.hiddenOrHasHiddenAncestor &&
							   above_contents->GetVisibility() == content::Visibility::VISIBLE;
	SetWebContentsViewVisible(contents, above_visible);
}

void DetachWebContentsView(content::WebContents *contents) {
	NSView *view = contents->GetNativeView().GetNativeNSView();
	if (view.superview != nil)
		[view removeFromSuperview];
}

void SetWebContentsViewVisible(content::WebContents *contents, bool visible) {
	NSView *view = contents->GetNativeView().GetNativeNSView();
	if (visible) {
		if (view.hidden)
			view.hidden = NO;
		if (contents->GetVisibility() != content::Visibility::VISIBLE)
			contents->WasShown();
	} else {
		if (!view.hidden)
			view.hidden = YES;
		if (contents->GetVisibility() != content::Visibility::HIDDEN)
			contents->WasHidden();
	}
}

bool IsWebContentsViewAttached(content::WebContents *contents) {
	if (!contents)
		return false;
	NSView *web_view = contents->GetNativeView().GetNativeNSView();
	if (web_view == nil || web_view.window == nil)
		return false;
	if (web_view.hiddenOrHasHiddenAncestor)
		return false;
	if (contents->GetVisibility() == content::Visibility::HIDDEN)
		return false;
	return true;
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
	return view != nil && !view.hiddenOrHasHiddenAncestor &&
		   contents->GetVisibility() != content::Visibility::HIDDEN;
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

static NSPasteboard *ActivePasteboard() {
	const char *test_name = std::getenv("RIARC_TEST_PASTEBOARD_NAME");
	if (test_name && test_name[0] != '\0') {
		NSString *name = [NSString stringWithUTF8String:test_name];
		if (name.length > 0) {
			return [NSPasteboard pasteboardWithName:name];
		}
	}
	return [NSPasteboard generalPasteboard];
}

void WriteClipboardText(const std::string &text) {
	if (text.empty())
		return;
	NSPasteboard *pasteboard = ActivePasteboard();
	[pasteboard clearContents];
	[pasteboard setString:[NSString stringWithUTF8String:text.c_str()]
				  forType:NSPasteboardTypeString];
}

void WriteClipboardImage(const std::vector<uint8_t> &png_bytes) {
	if (png_bytes.empty())
		return;
	@autoreleasepool {
		NSData *png_data = [NSData dataWithBytes:png_bytes.data() length:png_bytes.size()];
		if (!png_data || png_data.length == 0)
			return;
		NSPasteboard *pasteboard = ActivePasteboard();
		[pasteboard clearContents];
		[pasteboard setData:png_data forType:NSPasteboardTypePNG];
		NSBitmapImageRep *rep = [NSBitmapImageRep imageRepWithData:png_data];
		if (rep) {
			NSData *tiff_data = [rep TIFFRepresentation];
			if (tiff_data && tiff_data.length > 0) {
				[pasteboard setData:tiff_data forType:NSPasteboardTypeTIFF];
			}
		}
	}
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

	if (!IsWebContentsViewAttached(contents))
		return;
	NSView *view = contents->GetNativeView().GetNativeNSView();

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

std::vector<uint8_t> DecodeImageBytesToPNG(const uint8_t *bytes, size_t size, int max_dimension) {
	if (!bytes || size == 0 || max_dimension <= 0)
		return {};
	@autoreleasepool {
		CFDataRef input = CFDataCreateWithBytesNoCopy(kCFAllocatorDefault, bytes,
													  static_cast<CFIndex>(size), kCFAllocatorNull);
		if (!input)
			return {};
		CGImageSourceRef source = CGImageSourceCreateWithData(input, nullptr);
		CFRelease(input);
		if (!source)
			return {};
		if (CGImageSourceGetCount(source) == 0) {
			CFRelease(source);
			return {};
		}
		CFDictionaryRef options = (__bridge CFDictionaryRef) @{
			(__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
			(__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
			(__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(max_dimension),
			(__bridge NSString *)kCGImageSourceShouldCache: @NO,
		};
		CGImageRef image = CGImageSourceCreateThumbnailAtIndex(source, 0, options);
		if (!image)
			image = CGImageSourceCreateImageAtIndex(source, 0, nullptr);
		CFRelease(source);
		if (!image)
			return {};
		CFMutableDataRef output = CFDataCreateMutable(kCFAllocatorDefault, 0);
		if (!output) {
			CGImageRelease(image);
			return {};
		}
		CGImageDestinationRef dest =
			CGImageDestinationCreateWithData(output, CFSTR("public.png"), 1, nullptr);
		if (!dest) {
			CFRelease(output);
			CGImageRelease(image);
			return {};
		}
		CGImageDestinationAddImage(dest, image, nullptr);
		const bool ok = CGImageDestinationFinalize(dest);
		CFRelease(dest);
		CGImageRelease(image);
		std::vector<uint8_t> png;
		if (ok) {
			const CFIndex length = CFDataGetLength(output);
			const UInt8 *ptr = CFDataGetBytePtr(output);
			if (ptr && length > 0) {
				auto bytes_span =
					UNSAFE_BUFFERS(base::span<const uint8_t>(ptr, static_cast<size_t>(length)));
				png.assign(bytes_span.begin(), bytes_span.end());
			}
		}
		CFRelease(output);
		return png;
	}
}

int RunEngineMain(int argc, const char *const *argv) {
	return ChromeMain(argc, const_cast<const char **>(argv));
}

} // namespace riarc::platform
