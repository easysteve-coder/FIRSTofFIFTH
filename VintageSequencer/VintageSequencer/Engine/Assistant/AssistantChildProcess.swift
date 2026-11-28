import Foundation
import Darwin

// MARK: - AssistantChildProcess (v1.20.54, KI-Assistent)
//
// Übernommen aus Planarium (`PatchChildProcess`). Läuft nur auf einem Hintergrund-Thread,
// nie im Tick- oder Audiopfad.

/// One bounded run of a local program: its own process group, a fixed
/// working directory, an explicit environment, the input on stdin and both
/// output pipes read in parallel with limits. Cancel and deadline stop the
/// whole group (SIGTERM, SIGKILL after 2 s); the child is always reaped and
/// exactly one result is returned. No file descriptor, ignored signal or
/// signal mask of the app is inherited.
struct AssistantChildProcess {
    struct Output: Sendable {
        let status: Int32
        let stdout: Data
        let stderr: Data
    }

    enum Failure: Error, Equatable { case launch, timedOut, cancelled, stdoutTooLarge }

    final class Control: @unchecked Sendable {
        private let lock = NSLock()
        private var flag = false
        var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
        func cancel() { lock.lock(); flag = true; lock.unlock() }
    }

    let executable: String
    let arguments: [String]
    let environment: [String: String]
    let directory: String
    var input = Data()
    var stdoutLimit = 1024 * 1024
    var stderrLimit = 64 * 1024
    /// Zeilenweise Ausgabe (v1.20.79, Mitlesen): jede Zeile von stdout geht sofort hierhin; nur
    /// Zeilen, für die sie wahr liefert, kommen in `Output.stdout` (und zählen zur Grenze). Eine
    /// einzelne Zeile über `stdoutLimit` bricht ab.
    var onStdoutLine: (@Sendable (Data) -> Bool)?
    /// `waitpid(pid, &status, WNOHANG)`; replaced in tests to simulate a lost child.
    var waiter: @Sendable (pid_t, UnsafeMutablePointer<Int32>) -> pid_t = { waitpid($0, $1, WNOHANG) }
    /// Exit status reported when the child could not be waited for (already reaped elsewhere).
    static let lostStatus: Int32 = 255

    /// Monotonic "now" (seconds since boot); deadlines below are on this clock.
    static func now() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    func run(deadline: Date) async throws -> Output {
        try await run(until: Self.now() + deadline.timeIntervalSinceNow)
    }

    /// Runs until `end` on the monotonic clock (`now()`).
    func run(until end: TimeInterval) async throws -> Output {
        let control = Control()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Output, Error>) in
                // Eigener Thread statt globaler Warteschlange: ist deren Vorrat belegt, liefe die
                // Frist ab, bevor das Programm überhaupt startet (v1.20.54, Volllauf unter Last).
                let thread = Thread {
                    continuation.resume(with: Result { try self.runBlocking(until: end, control: control) })
                }
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        } onCancel: { control.cancel() }
    }

    func runBlocking(until end: TimeInterval, control: Control) throws -> Output {
        // Abbruch und Frist schon vor dem Start (Codex R11-07).
        if control.isCancelled { throw Failure.cancelled }
        if Self.now() >= end { throw Failure.timedOut }
        var stdinPipe: [Int32] = [-1, -1], stdoutPipe: [Int32] = [-1, -1], stderrPipe: [Int32] = [-1, -1]
        guard pipe(&stdinPipe) == 0 else { throw Failure.launch }
        guard pipe(&stdoutPipe) == 0 else { closeAll(stdinPipe); throw Failure.launch }
        guard pipe(&stderrPipe) == 0 else { closeAll(stdinPipe + stdoutPipe); throw Failure.launch }

        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { closeAll(stdinPipe + stdoutPipe + stderrPipe); throw Failure.launch }
        guard posix_spawnattr_init(&attributes) == 0 else {
            posix_spawn_file_actions_destroy(&actions); closeAll(stdinPipe + stdoutPipe + stderrPipe); throw Failure.launch
        }
        defer { posix_spawn_file_actions_destroy(&actions); posix_spawnattr_destroy(&attributes) }
        var all = sigset_t(), none = sigset_t()
        sigfillset(&all); sigemptyset(&none)
        // Jede Vorbereitung muss gelingen, sonst startet das Programm nicht (falscher Ordner,
        // geerbte Signale; R11-07).
        // Own process group (so a stop reaches grandchildren) and no inherited descriptors.
        // Default signal handling and an empty mask, whatever the app ignores or blocks (else a stop could be ignored).
        let setup: [Int32] = [
            posix_spawn_file_actions_adddup2(&actions, stdinPipe[0], 0),
            posix_spawn_file_actions_adddup2(&actions, stdoutPipe[1], 1),
            posix_spawn_file_actions_adddup2(&actions, stderrPipe[1], 2),
            posix_spawn_file_actions_addchdir_np(&actions, directory),
            posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK)),
            posix_spawnattr_setpgroup(&attributes, 0),
            posix_spawnattr_setsigdefault(&attributes, &all),
            posix_spawnattr_setsigmask(&attributes, &none),
        ]
        guard setup.allSatisfy({ $0 == 0 }) else { closeAll(stdinPipe + stdoutPipe + stderrPipe); throw Failure.launch }

        let argv = ([executable] + arguments).map { strdup($0) } + [nil]
        let envp = environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { argv.forEach { free($0) }; envp.forEach { free($0) } }

        var pid: pid_t = 0
        let spawned = posix_spawn(&pid, executable, &actions, &attributes, argv, envp)
        close(stdinPipe[0]); close(stdoutPipe[1]); close(stderrPipe[1])
        let inFD = stdinPipe[1], outFD = stdoutPipe[0], errFD = stderrPipe[0]
        guard spawned == 0 else { closeAll([inFD, outFD, errFD]); throw Failure.launch }

        let nonBlocking = [inFD, outFD, errFD].allSatisfy { fd in
            let flags = fcntl(fd, F_GETFL)
            return flags >= 0 && fcntl(fd, F_SETFL, flags | O_NONBLOCK) == 0
        }
        guard nonBlocking, fcntl(inFD, F_SETNOSIGPIPE, 1) == 0 else {
            // Ohne nicht blockierende Pipes könnte der Lauf hängen: Gruppe beenden und ernten.
            kill(-pid, SIGKILL)
            var status: Int32 = 0
            while waitpid(pid, &status, 0) == -1 && errno == EINTR {}
            closeAll([inFD, outFD, errFD])
            throw Failure.launch
        }

        var inOpen = true, outOpen = true, errOpen = true
        var written = 0
        var out = Data(), err = Data(), pending = Data()
        func take(_ line: Data) {
            guard let onStdoutLine, onStdoutLine(line) else { return }
            if out.count + line.count + 1 > stdoutLimit { if failure == nil { failure = .stdoutTooLarge } }
            else { out.append(line); out.append(UInt8(ascii: "\n")) }
        }
        func lines(_ chunk: ArraySlice<UInt8>) {
            pending.append(contentsOf: chunk)
            while let nl = pending.firstIndex(of: UInt8(ascii: "\n")) {
                let line = pending[pending.startIndex..<nl]
                if !line.isEmpty { take(Data(line)) }
                pending = Data(pending[(nl + 1)...])
            }
            if pending.count > stdoutLimit, failure == nil { failure = .stdoutTooLarge; pending = Data() }
        }
        var failure: Failure?
        // Monotonic clock: a changed wall clock cannot stretch or shorten the run.
        func now() -> TimeInterval { Self.now() }
        var stopSent: TimeInterval?, killSent = false
        var exited = false, lost = false, exitStatus: Int32 = 0, exitedAt = TimeInterval.infinity
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)

        func closeInput() { if inOpen { close(inFD); inOpen = false } }
        if input.isEmpty { closeInput() }

        while true {
            if failure == nil {
                if control.isCancelled { failure = .cancelled } else if now() >= end { failure = .timedOut }
            }
            if failure != nil, stopSent == nil, !exited { kill(-pid, SIGTERM); stopSent = now() }
            if let stopSent, !killSent, now() - stopSent > 2 { kill(-pid, SIGKILL); killSent = true }

            if !exited {
                var status: Int32 = 0
                let result = waiter(pid, &status)
                if result == pid {
                    exited = true; exitStatus = status; exitedAt = now()
                    kill(-pid, SIGKILL)  // anything left in the group
                } else if result == -1 && errno != EINTR {
                    // ECHILD or worse: the child can no longer be waited for. Stop the group and end the run.
                    exited = true; lost = true; exitedAt = now()
                    kill(-pid, SIGKILL)
                }
            }
            if exited && (failure != nil || (!outOpen && !errOpen) || now() - exitedAt > 1) { break }

            var fds: [pollfd] = []
            if inOpen { fds.append(pollfd(fd: inFD, events: Int16(POLLOUT), revents: 0)) }
            if outOpen { fds.append(pollfd(fd: outFD, events: Int16(POLLIN), revents: 0)) }
            if errOpen { fds.append(pollfd(fd: errFD, events: Int16(POLLIN), revents: 0)) }
            if fds.isEmpty { usleep(20_000); continue }
            _ = poll(&fds, nfds_t(fds.count), 50)

            for entry in fds where entry.revents != 0 {
                if entry.fd == inFD {
                    let n = input.withUnsafeBytes { raw in write(inFD, raw.baseAddress! + written, min(raw.count - written, 64 * 1024)) }
                    if n > 0 { written += n; if written >= input.count { closeInput() } }
                    else if n < 0 && errno != EAGAIN { closeInput() }
                } else {
                    let n = read(entry.fd, &buffer, buffer.count)
                    if n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR) {
                        if entry.fd == outFD {
                            close(outFD); outOpen = false
                            if onStdoutLine != nil, !pending.isEmpty { take(pending); pending = Data() }
                        } else { close(errFD); errOpen = false }
                    } else if n > 0 {
                        if entry.fd == outFD, onStdoutLine != nil {
                            lines(buffer[0..<n])
                        } else if entry.fd == outFD {
                            if out.count + n > stdoutLimit { if failure == nil { failure = .stdoutTooLarge } }
                            else { out.append(contentsOf: buffer[0..<n]) }
                        } else if err.count < stderrLimit {
                            err.append(contentsOf: buffer[0..<min(n, stderrLimit - err.count)])
                        }
                    }
                }
            }
        }
        closeInput()
        if outOpen { close(outFD) }
        if errOpen { close(errFD) }
        if let failure { throw failure }
        let code: Int32 = lost ? Self.lostStatus : (exitStatus & 0x7f) == 0 ? (exitStatus >> 8) & 0xff : 128 + (exitStatus & 0x7f)
        return Output(status: code, stdout: out, stderr: err)
    }

    private func closeAll(_ fds: [Int32]) { fds.filter { $0 >= 0 }.forEach { close($0) } }
}
