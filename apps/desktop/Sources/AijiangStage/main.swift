import Cocoa
import Foundation

let launchOptions = LaunchOptions.parse(CommandLine.arguments)
let app = NSApplication.shared
let controller = StageController(options: launchOptions)
app.delegate = controller
app.setActivationPolicy(.accessory)
app.run()
