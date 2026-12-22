import ArgumentParser
import Foundation
import SayingTypeCore

/// Counts the words in what a person has kept, and lists what may have been heard wrong.
///
/// Not in `FileCommands`: it reads one person's sentences, and has no reason to run as the
/// app.
struct Words: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "words",
        abstract:
            "Count the words in the sentences you have kept, and list what may have been heard wrong.",
        discussion: """
            Reads the sentences the app keeps once keeping them is switched on in its \
            settings, and prints, here and nowhere else: the words you use most, runs of \
            words that come back together and are not one word to the system, words that \
            sound the same and are written differently, what sounds like a dictionary term \
            or one of your frequent words and is written otherwise, and what the dictionary \
            and the rules change most. Each comes with its count and a few pieces of the \
            sentences it was in, so that you can tell which was meant.

            It proposes and writes nothing: no dictionary or rule file is touched. A word \
            you want is added with `sayingtype teach` or in your own dictionary.

            Your own dictionary is read, as the app reads it, to know what it has already.
            """
    )

    @OptionGroup var options: PipelineOptions

    @Option(
        name: .long,
        help: """
            The file of kept sentences. Defaults to \
            ~/Library/Application Support/SayingType/history/\(HistoryStore.fileName).
            """)
    var history: String?

    @Option(name: .long, help: "How many to list in each part.")
    var top = 20

    @Option(name: .long, help: "How many times something must come up to be listed.")
    var atLeast = 2

    func run() throws {
        let file =
            history.map { URL(fileURLWithPath: $0) }
            ?? UserLocations.historyDirectory.appendingPathComponent(HistoryStore.fileName)
        let reading = HistoryStore.read(file)
        if let problem = reading.problem {
            FileHandle.standardError.write(Data("\(problem)\n".utf8))
        }
        guard !reading.sentences.isEmpty else {
            print(
                "沒有保留的句子。先在 SayingType 的設定裡打開「在這台 Mac 上保留聽寫的句子」，"
                    + "說過一些話之後再來。")
            return
        }
        let pipeline = try options.makePipeline()
        let report = UsageReport(
            reading.sentences, dictionary: pipeline.resolver.dictionary,
            limits: UsageReport.Limits(shown: top, atLeast: atLeast))
        print(report.rendered, terminator: "")
    }
}
