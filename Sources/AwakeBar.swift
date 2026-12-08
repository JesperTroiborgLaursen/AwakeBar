import AppKit
import ServiceManagement
import SwiftUI

@main
struct AwakeBarApp: App {
    @StateObject private var model = AwakeModel()

    var body: some Scene {
        MenuBarExtra {
            MenuContent(model: model)
        } label: {
            Image(systemName: model.anyActive ? "cup.and.saucer.fill" : "cup.and.saucer")
        }
        .menuBarExtraStyle(.window)
    }
}

struct MenuContent: View {
    @ObservedObject var model: AwakeModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Toggle(isOn: Binding(get: { model.screenOn }, set: { model.setScreen($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keep screen on")
                    UntilLabel(active: model.screenOn, until: model.screenUntil)
                }
            }

            Toggle(isOn: Binding(get: { model.lidAwake }, set: { model.setLid($0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Stay awake with lid closed")
                    UntilLabel(active: model.lidAwake, until: model.lidUntil)
                }
            }

            Picker("Duration", selection: $model.hours) {
                ForEach(AwakeModel.hourOptions, id: \.self) { h in
                    Text(h == 1 ? "1 hour" : "\(h) hours").tag(h)
                }
            }

            if let error = model.error {
                Text(error).font(.caption).foregroundStyle(.red)
            }

            Divider()

            Toggle("Open at login", isOn: Binding(get: { model.openAtLogin }, set: { model.setOpenAtLogin($0) }))
                .toggleStyle(.checkbox)

            Button("Quit AwakeBar") { NSApp.terminate(nil) }
        }
        .toggleStyle(.switch)
        .padding(14)
        .frame(width: 270)
        .onAppear { model.refresh() }
    }
}

struct UntilLabel: View {
    let active: Bool
    let until: Date?

    var body: some View {
        if active {
            Group {
                if let until, until > Date() {
                    Text("until \(until, style: .time)")
                } else {
                    Text("on")
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }
}

@MainActor
final class AwakeModel: ObservableObject {
    static let hourOptions = [1, 2, 3, 4, 6, 8, 12, 24]
    private static let lidPidFile = "/var/run/awakebar-lid.pid"
    private let defaults = UserDefaults.standard

    @Published var screenOn = false
    @Published var lidAwake = false
    @Published var screenUntil: Date?
    @Published var lidUntil: Date?
    @Published var openAtLogin = false
    @Published var error: String?
    @Published var hours: Int {
        didSet { defaults.set(hours, forKey: "hours") }
    }

    private var timer: Timer?

    var anyActive: Bool { screenOn || lidAwake }

    init() {
        let saved = UserDefaults.standard.integer(forKey: "hours")
        hours = Self.hourOptions.contains(saved) ? saved : 3
        screenUntil = defaults.object(forKey: "screenUntil") as? Date
        lidUntil = defaults.object(forKey: "lidUntil") as? Date

        if !defaults.bool(forKey: "didSetUpLogin") {
            defaults.set(true, forKey: "didSetUpLogin")
            setOpenAtLogin(true)
        }

        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    func refresh() {
        screenOn = Shell.run("/usr/bin/pgrep", ["-x", "caffeinate"]).status == 0
        let pmset = Shell.run("/usr/bin/pmset", ["-g"]).output
        lidAwake = pmset.split(separator: "\n").contains { line in
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            return parts.count >= 2 && parts[0] == "SleepDisabled" && parts[1] == "1"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    func setScreen(_ on: Bool) {
        error = nil
        _ = Shell.run("/usr/bin/pkill", ["-x", "caffeinate"])
        if on {
            let seconds = hours * 3600
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
            process.arguments = ["-dimsu", "-t", String(seconds)]
            do {
                try process.run()
                screenUntil = Date().addingTimeInterval(TimeInterval(seconds))
            } catch {
                self.error = "Could not start caffeinate: \(error.localizedDescription)"
                screenUntil = nil
            }
        } else {
            screenUntil = nil
        }
        defaults.set(screenUntil, forKey: "screenUntil")
        refreshSoon()
    }

    func setLid(_ on: Bool) {
        error = nil
        stopUserLidTimer()
        let seconds = hours * 3600
        let value = on ? "1" : "0"
        let hasRootTimer = FileManager.default.fileExists(atPath: Self.lidPidFile)

        if !hasRootTimer,
           Shell.run("/usr/bin/sudo", ["-n", "/usr/bin/pmset", "-a", "disablesleep", value]).status == 0 {
            if on { startUserLidTimer(seconds: seconds) }
            lidUntil = on ? Date().addingTimeInterval(TimeInterval(seconds)) : nil
            defaults.set(lidUntil, forKey: "lidUntil")
            refreshSoon()
            return
        }

        setLidWithPassword(on)
    }

    private func startUserLidTimer(seconds: Int) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep \(seconds); /usr/bin/sudo -n /usr/bin/pmset -a disablesleep 0"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        if (try? process.run()) != nil {
            defaults.set(Int(process.processIdentifier), forKey: "lidTimerPid")
        }
    }

    private func stopUserLidTimer() {
        let pid = defaults.integer(forKey: "lidTimerPid")
        defaults.removeObject(forKey: "lidTimerPid")
        guard pid > 0,
              Shell.run("/bin/ps", ["-o", "args=", "-p", String(pid)]).output.contains("disablesleep")
        else { return }
        _ = Shell.run("/usr/bin/pkill", ["-P", String(pid)])
        kill(pid_t(pid), SIGTERM)
    }

    private func setLidWithPassword(_ on: Bool) {
        let pid = Self.lidPidFile
        let stopTimer = "if [ -f \(pid) ]; then /usr/bin/pkill -P $(cat \(pid)); kill $(cat \(pid)); rm -f \(pid); fi"
        let command: String
        if on {
            let seconds = hours * 3600
            command = """
            \(stopTimer); /usr/bin/pmset -a disablesleep 1; \
            /usr/bin/nohup /bin/sh -c 'echo $$ > \(pid); sleep \(seconds); /usr/bin/pmset -a disablesleep 0; rm -f \(pid)' >/dev/null 2>&1 &
            """
        } else {
            command = "\(stopTimer); /usr/bin/pmset -a disablesleep 0"
        }

        var errorInfo: NSDictionary?
        let script = NSAppleScript(source: "do shell script \"\(command)\" with administrator privileges")
        script?.executeAndReturnError(&errorInfo)

        if let errorInfo {
            let code = errorInfo[NSAppleScript.errorNumber] as? Int
            if code != -128 {
                error = errorInfo[NSAppleScript.errorMessage] as? String ?? "Could not change lid setting"
            }
        } else {
            lidUntil = on ? Date().addingTimeInterval(TimeInterval(hours * 3600)) : nil
            defaults.set(lidUntil, forKey: "lidUntil")
        }
        refreshSoon()
    }

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            self.error = "Open at login: \(error.localizedDescription)"
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    private func refreshSoon() {
        refresh()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.refresh() }
    }
}

enum Shell {
    static func run(_ path: String, _ args: [String]) -> (status: Int32, output: String) {
        let process = Process()
        let pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return (-1, "")
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(decoding: data, as: UTF8.self))
    }
}
