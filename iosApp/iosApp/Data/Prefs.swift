// SPDX-FileCopyrightText: 2026 umutlab
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

enum Prefs {
    static let maxHeight = "maxHeight"
    static let maxHeightMobile = "maxHeightMobile"
    static let audioOnly = "audioOnly"
    static let autoPiP = "autoPiP"
    static let watchHistory = "watchHistory"
    static let searchHistory = "searchHistory"

    static func register() {
        UserDefaults.standard.register(defaults: [
            maxHeight: 0, maxHeightMobile: 720, audioOnly: false, autoPiP: true,
            watchHistory: true, searchHistory: true,
        ])
    }

    static func bool(_ key: String) -> Bool { UserDefaults.standard.bool(forKey: key) }
    static func int(_ key: String) -> Int { UserDefaults.standard.integer(forKey: key) }
}
