import VoiceFlowCore

private func down(_ time: Double, control: Bool = false, others: Bool = false) -> HotkeyEvent {
    .triggerDown(time: time, controlHeld: control, otherModifiersHeld: others)
}

private func cmdDown(_ time: Double, others: Bool = false) -> HotkeyEvent {
    .commandDown(time: time, otherModifiersHeld: others)
}

func hotkeyChecks(_ t: Checks) {
    t.run("hold then release dictates") {
        var m = HotkeyStateMachine()
        t.equal(m.handle(down(0)).actions, [.startCapture(.dictation), .scheduleTick(after: 0.18)])
        t.equal(m.handle(.tick(time: 0.18)).actions, [.activate(.dictation, handsFree: false)])
        t.equal(m.handle(.triggerUp(time: 2)).actions, [.finish])
        t.equal(m.state, .idle)
    }

    t.run("quick tap is discarded silently") {
        var m = HotkeyStateMachine()
        _ = m.handle(down(0))
        t.equal(m.handle(.triggerUp(time: 0.08)).actions, [.cancel(silent: true)])
        t.equal(m.handle(.tick(time: 0.18)).actions, [])  // late tick from that press
        t.equal(m.state, .idle)
    }

    t.run("option used in a shortcut is ignored") {
        var m = HotkeyStateMachine()
        _ = m.handle(down(0))
        t.equal(m.handle(.otherKeyDown).actions, [.cancel(silent: true)])
        t.equal(m.handle(.triggerUp(time: 0.3)).actions, [])
    }

    t.run("option with command already held never starts") {
        var m = HotkeyStateMachine()
        t.equal(m.handle(down(0, others: true)).actions, [])
        t.equal(m.state, .idle)
    }

    t.run("modifier after activation cancels visibly") {
        var m = HotkeyStateMachine()
        _ = m.handle(down(0))
        _ = m.handle(.tick(time: 0.2))
        t.equal(m.handle(.otherModifierDown).actions, [.cancel(silent: false)])
    }

    t.run("escape while holding cancels and is swallowed") {
        var m = HotkeyStateMachine()
        _ = m.handle(down(0))
        _ = m.handle(.tick(time: 0.2))
        let result = m.handle(.escapeDown)
        t.equal(result.actions, [.cancel(silent: false)])
        t.expect(result.swallow)
    }

    t.run("double tap on command enters hands-free until the next command tap") {
        var m = HotkeyStateMachine()
        t.equal(m.handle(cmdDown(0)).actions, [])
        t.equal(m.handle(.commandUp(time: 0.1)).actions, [])
        t.equal(m.handle(cmdDown(0.3)).actions, [])
        t.equal(m.handle(.commandUp(time: 0.38)).actions, [.startCapture(.dictation), .activate(.dictation, handsFree: true)])
        t.expect(m.isHandsFree)
        t.equal(m.handle(.otherKeyDown).actions, [])          // typing keeps listening
        t.equal(m.handle(down(3)).actions, [])                // so does ⌥
        t.equal(m.handle(.triggerUp(time: 3.1)).actions, [])
        t.equal(m.handle(cmdDown(5)).actions, [])             // finish on release, not press
        t.equal(m.handle(.commandUp(time: 5.1)).actions, [.finish])
        t.equal(m.state, .idle)
    }

    t.run("command shortcuts while hands-free don't stop it") {
        var m = HotkeyStateMachine()
        _ = m.handle(.toggleHandsFree)
        _ = m.handle(cmdDown(1))
        _ = m.handle(.otherKeyDown)                            // ⌘C
        t.equal(m.handle(.commandUp(time: 1.2)).actions, [])
        _ = m.handle(cmdDown(2))
        t.equal(m.handle(.commandUp(time: 3)).actions, [])    // a long ⌘ hold isn't a tap
        t.expect(m.isHandsFree)
    }

    t.run("command shortcuts are not taps") {
        var m = HotkeyStateMachine()
        _ = m.handle(cmdDown(0))
        _ = m.handle(.otherKeyDown)                            // ⌘C
        _ = m.handle(.commandUp(time: 0.1))
        _ = m.handle(cmdDown(0.2))
        _ = m.handle(.otherKeyDown)                            // ⌘V
        t.equal(m.handle(.commandUp(time: 0.3)).actions, [])
        _ = m.handle(cmdDown(0.4, others: true))               // ⌥⌘
        t.equal(m.handle(.commandUp(time: 0.45)).actions, [])
        t.equal(m.state, .idle)
    }

    t.run("slow second command tap is not a double tap") {
        var m = HotkeyStateMachine()
        _ = m.handle(cmdDown(0))
        _ = m.handle(.commandUp(time: 0.1))
        _ = m.handle(cmdDown(1.0))
        t.equal(m.handle(.commandUp(time: 1.1)).actions, [])
        t.equal(m.state, .idle)
    }

    t.run("option double tap no longer starts hands-free") {
        var m = HotkeyStateMachine()
        _ = m.handle(down(0))
        _ = m.handle(.triggerUp(time: 0.1))
        t.equal(m.handle(down(0.3)).actions, [.startCapture(.dictation), .scheduleTick(after: 0.18)])
    }

    t.run("command while holding option cancels") {
        var m = HotkeyStateMachine()
        _ = m.handle(down(0))
        t.equal(m.handle(cmdDown(0.05, others: true)).actions, [.cancel(silent: true)])
    }

    t.run("escape cancels hands-free") {
        var m = HotkeyStateMachine()
        _ = m.handle(.toggleHandsFree)
        let result = m.handle(.escapeDown)
        t.equal(result.actions, [.cancel(silent: false)])
        t.expect(result.swallow)
    }

    t.run("menu toggle starts and finishes hands-free") {
        var m = HotkeyStateMachine()
        t.equal(m.handle(.toggleHandsFree).actions, [.startCapture(.dictation), .activate(.dictation, handsFree: true)])
        t.equal(m.handle(.toggleHandsFree).actions, [.finish])
    }

    t.run("control switches to command mode") {
        var m = HotkeyStateMachine()
        _ = m.handle(down(0))
        t.equal(m.handle(.controlDown).actions, [.modeChanged(.command)])
        t.equal(m.handle(.tick(time: 0.2)).actions, [.activate(.command, handsFree: false)])
        t.equal(m.handle(.triggerUp(time: 1)).actions, [.finish])
    }

    t.run("control held first starts command mode") {
        var m = HotkeyStateMachine()
        t.equal(m.handle(down(0, control: true)).actions.first, .startCapture(.command))
    }
}
