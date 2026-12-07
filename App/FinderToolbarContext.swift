import Foundation
import MenuMateCore

enum FinderToolbarContext {
    enum Failure: LocalizedError {
        case automationUnavailable
        case folderUnavailable
        case selectionUnavailable
        case tooManyItems
        case selectionDoesNotMatch

        var errorDescription: String? {
            switch self {
            case .automationUnavailable: return String(localized: "finderToolbar.automationUnavailable")
            case .folderUnavailable: return String(localized: "finderToolbar.folderUnavailable")
            case .selectionUnavailable: return String(localized: "finderToolbar.selectionUnavailable")
            case .tooManyItems: return String(localized: "finderToolbar.tooManyItems")
            case .selectionDoesNotMatch: return String(localized: "finderToolbar.selectionDoesNotMatch")
            }
        }
    }

    /// Só o app principal consulta o Finder. A extensão entrega a solicitação assinada.
    static func readPaths(for target: FinderToolbarTarget) throws -> [String] {
        guard Permissions.finderAutomationState() == .granted else { throw Failure.automationUnavailable }

        let query: String
        switch target {
        case .folder:
            query = """
                if (count of Finder windows) is 0 then return ""
                set folderURL to URL of (target of front Finder window)
                if folderURL is missing value then return ""
                return folderURL
                """
        case .selection:
            query = """
                set selectedItems to get selection
                if (count of selectedItems) is greater than \(IPC.maxPaths) then return "too-many"
                set itemURLs to {}
                repeat with selectedItem in selectedItems
                    set end of itemURLs to URL of (contents of selectedItem)
                end repeat
                set AppleScript's text item delimiters to linefeed
                return itemURLs as text
                """
        }
        let script = """
            tell application "/System/Library/CoreServices/Finder.app"
                with timeout of 2 seconds
                    \(query)
                end timeout
            end tell
            """
        let result = ShellRunner.run("/usr/bin/osascript", ["-e", script], timeout: 3)
        let failure: Failure = target == .folder ? .folderUnavailable : .selectionUnavailable
        guard result.exitCode == 0, !result.timedOut else { throw failure }
        return try paths(from: result.stdout, for: target)
    }

    static func paths(from output: String, for target: FinderToolbarTarget) throws -> [String] {
        let lines = output.split(separator: "\n")
        if target == .selection && (lines.count == 1 && lines.first == "too-many" || lines.count > IPC.maxPaths) {
            throw Failure.tooManyItems
        }
        let paths = lines.compactMap { line -> String? in
            guard let url = URL(string: String(line)), url.isFileURL, url.path.hasPrefix("/") else { return nil }
            return url.path
        }
        guard !paths.isEmpty, paths.count == lines.count, target != .folder || paths.count == 1 else {
            throw target == .folder ? Failure.folderUnavailable : .selectionUnavailable
        }
        return paths
    }
}
