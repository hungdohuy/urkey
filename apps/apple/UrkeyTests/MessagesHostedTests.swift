import Testing
@testable import Urkey
@testable import UrkeyKit

// The words on the lock screen (design §4.12). App-hosted: `Messages` belongs to the app target.

@Test @MainActor func everyLockReasonHasItsOwnMessage() {
    #expect(LockReason.manual.message == "Locked.")
    #expect(LockReason.idle(minutes: 1).message == "Locked after 1 minute of inactivity.")
    #expect(LockReason.idle(minutes: 10).message == "Locked after 10 minutes of inactivity.")
    #expect(LockReason.screenLocked.message == "Locked when the screen locked.")
    #expect(LockReason.userSwitch.message == "Locked when you switched users.")
    #expect(LockReason.sleep.message.hasPrefix("Locked when your "))
    #expect(LockReason.background(minutes: 0).message == "Locked when you left UrKey.")
    #expect(LockReason.background(minutes: 1).message == "Locked after 1 minute in the background.")
    #expect(LockReason.background(minutes: 15).message == "Locked after 15 minutes in the background.")
}
