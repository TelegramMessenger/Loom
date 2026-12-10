import LoomUIWindows

let thread = try LoomCompositionThread()
LoomHostWindow.lastWindowClosed = { try? LoomCompositionThread.quit() }
try AppWindow(thread: thread).show()
try LoomCompositionThread.runUntilQuit()
