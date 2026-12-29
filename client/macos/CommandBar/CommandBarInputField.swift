import AppKit
import SwiftUI

/// Compatibility alias preserving existing Command Bar and Inline URL Bar callers
/// while unifying omnibar input behavior and CJK IME protection in `OmnibarTextField`.
typealias CommandBarInputField = OmnibarTextField
