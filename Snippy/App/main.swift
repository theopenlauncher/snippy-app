// SPDX-License-Identifier: GPL-3.0-or-later
//
// AppKit entry point. Snippy uses the AppKit lifecycle (see ARCHITECTURE.md §2).

import AppKit

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.run()
