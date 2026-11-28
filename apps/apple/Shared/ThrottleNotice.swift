import SwiftUI
import UrkeyAppModel

/// "Too many attempts. Try again in 2:30." while the master-password field waits (ADR 0025). The text
/// is a plain warning banner; VoiceOver hears the remaining time when the wait starts, every minute,
/// at 30 and 10 seconds and when it ends, not every second.
struct ThrottleNotice: View {
    let countdown: ThrottleCountdown
    let identifier: String

    var body: some View {
        Group {
            if let text = countdown.message {
                VStack(spacing: Theme.space2) {
                    Illustration(.wait, size: 88)
                    Banner(kind: .warning, text: text)
                        .accessibilityIdentifier(identifier)
                }
            }
        }
        .onChange(of: countdown.announcementID) {
            AccessibilityNotification.Announcement(countdown.announcement).post()
        }
    }
}
