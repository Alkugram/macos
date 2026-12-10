import LoomCore

extension LoomTelegramLibraries {
    public static let alkugram = LoomLibrary(name: "alkugram", summary: "AlkuGram's own settings, stored on this device.", functions: [
        LoomFunction("settings", ["page"], kind: .source, access: .app, summary: "Source for a settings page; all texts localized. Page \"\" (the main screen): ready, pages (id, title, summary, first) and version. A category id: ready, title, rows (id, kind toggle or choice, title, info, on, value, first) and footer."),
        LoomFunction("open", ["id"], kind: .action, access: .app, summary: "Pushes the settings page of the category with this id."),
        LoomFunction("toggle", ["id"], kind: .action, access: .app, summary: "Flips the toggle row with this id."),
        LoomFunction("options", ["id"], kind: .pure, access: .app, summary: "The choice row's options as ui.menu records (title, id)."),
        LoomFunction("choose", ["id", "value"], kind: .action, access: .app, summary: "Sets the choice row with this id to value."),
    ])
}
