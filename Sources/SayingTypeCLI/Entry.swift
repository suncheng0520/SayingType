import SayingTypeCommands

/// `sayingtype`: every command, and nothing of its own.
///
/// The commands are a library so that the app can run the ones that read a file as
/// itself. This is a type with `@main` and not a `main.swift`, because in top-level code
/// `SayingType.main()` resolves to the synchronous `main`, which refuses a command that
/// is asynchronous, as most of these are.
@main
enum Entry {
    static func main() async {
        await SayingType.main()
    }
}
