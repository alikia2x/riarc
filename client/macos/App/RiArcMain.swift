import AppKit

// RiArc owns main(). The executable links Chromium Framework directly and
// asks the engine to start; the engine calls back once browser services are
// ready, and the client builds its windows from that callback.

private func engineReady(_ context: UnsafeMutableRawPointer?, _ api: UnsafePointer<ri_api_v2>?) {
	_ = RiArcStartup.handleEngineReady(api: api)
}

private func engineShutdown(_ context: UnsafeMutableRawPointer?) {
	riarcClientStop()
}

@main
struct RiArcMain {
	static func main() {
		var arguments = CommandLine.arguments
		let configuredProductDir = (Bundle.main.object(forInfoDictionaryKey: "CrProductDirName") as? String)?
			.trimmingCharacters(in: .whitespacesAndNewlines)
		if WorkspaceStoragePath.explicitUserDataDir(arguments: arguments) == nil,
			configuredProductDir?.isEmpty != false
		{
			let defaultDir = WorkspaceStoragePath.resolveUserDataDirectoryURL(arguments: arguments)
			arguments.append("--user-data-dir=\(defaultDir.path)")
		}
		let strings: [UnsafeMutablePointer<CChar>?] = arguments.map { strdup($0) }
		defer { strings.forEach { free($0) } }

		var config = ri_engine_config()
		config.struct_size = UInt32(MemoryLayout<ri_engine_config>.size)
		config.on_engine_ready = engineReady
		config.on_engine_shutdown = engineShutdown
		config.context = nil

		let status: ri_status = strings.withUnsafeBufferPointer { buffer in
			let argv = buffer.map { UnsafePointer<CChar>($0) }
			return argv.withUnsafeBufferPointer { pointers in
				config.argc = Int32(pointers.count)
				config.argv = pointers.baseAddress
				return ri_engine_run(&config)
			}
		}
		exit(status == RI_OK ? 0 : 1)
	}
}
