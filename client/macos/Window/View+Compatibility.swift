import SwiftUI

extension View {
	@ViewBuilder
	func onValueChange<V: Equatable>(
		of value: V,
		perform action: @escaping (_ newValue: V) -> Void
	) -> some View {
		if #available(macOS 14.0, *) {
			onChange(of: value) { _, newValue in
				action(newValue)
			}
		} else {
			onChange(of: value, perform: action)
		}
	}
}
