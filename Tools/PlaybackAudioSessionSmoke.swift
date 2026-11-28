import Foundation

@main
enum PlaybackAudioSessionSmoke {
    static func main() throws {
        var effects: [PlaybackAudioSession.Configuration?] = []
        let session = PlaybackAudioSession(apply: { effects.append($0) })
        let pip = UUID(), navigation = UUID(), voice = UUID()
        try session.acquire(pip, owner: .pictureInPicture)
        try session.acquire(navigation, owner: .playback)
        precondition(effects.count == 1, "ordinary audio must not reconfigure a valid PiP session")
        try session.release(navigation)
        precondition(effects.count == 1 && effects.last! != nil, "navigation ending deactivated PiP")
        try session.acquire(voice, owner: .microphone)
        precondition(effects.last!! == .init(pictureInPicture: true, microphone: true))
        try session.release(voice)
        precondition(effects.last!! == .init(pictureInPicture: true, microphone: false))
        try session.acquire(pip, owner: .pictureInPicture)
        precondition(effects.count == 3)
        session.invalidate()
        try session.acquire(pip, owner: .pictureInPicture)
        precondition(effects.count == 4, "interruption recovery must reactivate")
        try session.release(pip)
        precondition(effects.count == 5 && effects.last! == nil)
        try session.release(pip)
        precondition(effects.count == 5, "duplicate release changed session")
        let audio = UUID()
        try session.acquire(audio, owner: .playback)
        try session.acquire(pip, owner: .pictureInPicture)
        try session.release(pip)
        precondition(effects.last!! == .init(pictureInPicture: false, microphone: false), "stopping PiP deactivated remaining audio")
        try session.release(audio)
        let keepAlive = UUID()
        try session.acquire(keepAlive, owner: .silentKeepAlive)
        try session.acquire(audio, owner: .playback)
        try session.release(audio)
        precondition(effects.last! != nil && session.diagnosticSummary().contains("silentKeepAlive"), "audio teardown deactivated silent keep-alive")
        try session.acquire(pip, owner: .pictureInPicture)
        try session.release(keepAlive)
        precondition(effects.last!! == .init(pictureInPicture: true, microphone: false), "stopping silent keep-alive deactivated PiP")
        try session.release(pip)
        precondition(effects.last! == nil)
        let experiment = UUID()
        try session.acquire(keepAlive, owner: .silentKeepAlive)
        try session.acquire(experiment, owner: .mediaButtonTest)
        precondition(effects.last!!.exclusiveMediaTest)
        try session.acquire(pip, owner: .pictureInPicture)
        try session.release(keepAlive)
        precondition(effects.last!!.exclusiveMediaTest, "other owner release lost exclusive test session")
        try session.release(experiment)
        precondition(!effects.last!!.exclusiveMediaTest && effects.last!!.pictureInPicture, "test shutdown must restore remaining mixed session")
        try session.release(pip)
        precondition(effects.last! == nil)
        print("PASS: exclusive media button test preserves ownership and restores mixed playback on shutdown")
        var rejected = true; var activations = 0
        let failing = PlaybackAudioSession(apply: { _ in
            activations += 1
            if rejected { throw NSError(domain: "expected", code: 1) }
        })
        do { try failing.acquire(pip, owner: .pictureInPicture); fatalError("expected activation failure") } catch { }
        rejected = false
        try failing.acquire(pip, owner: .pictureInPicture)
        precondition(activations == 2, "failed activation was incorrectly cached")
        try failing.release(pip)
        var rejectRelease = true
        let retryRelease = PlaybackAudioSession(apply: { value in
            if value == nil && rejectRelease { throw NSError(domain: "expected-release", code: 2) }
        })
        try retryRelease.acquire(audio, owner: .playback)
        do { try retryRelease.release(audio); fatalError("expected release failure") } catch { }
        precondition(retryRelease.diagnosticSummary().contains("playback"))
        rejectRelease = false
        try retryRelease.release(audio)
        precondition(!retryRelease.diagnosticSummary().contains("playback"))
        print("PASS: PiP/silent keep-alive/audio ownership, microphone transitions, final release and activation/release retry")
    }
}
