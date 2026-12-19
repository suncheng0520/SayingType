import ArgumentParser
import Foundation
import SayingTypeCore

struct Teach: ParsableCommand {
    static let configuration = CommandConfiguration(
        commandName: "teach",
        abstract: "Say that something the dictionary let through should have been another word.",
        discussion: """
            What the app's history window does when a word is taught there. The word is \
            added to \(TaughtTerms.fileName) in your own dictionary directory, as one more \
            alias of the term it should have been, and that file is read after every \
            other, so it is what happens from the next sentence on. A file you keep by \
            hand is never rewritten.

            If the dictionary already writes the word you meant in a way of its own, the \
            lesson takes that spelling: teaching 奧德賽 where the dictionary writes \
            《奧德賽》 adds an alias to the title and does not make a second term.

            It replaces the word wherever it is heard. A word that is wrong only in some \
            company wants a rule in your own rules directory, not this.
            """
    )

    @OptionGroup var options: PipelineOptions

    @Option(
        name: .customLong("try"),
        help: "A sentence to run before and after, to see what the lesson does to it.")
    var sentence: String?

    @Flag(name: .long, help: "Say what would be taught and write nothing.")
    var dryRun = false

    @Argument(help: "What was written.")
    var heard: String

    @Argument(help: "What was meant.")
    var meant: String

    func run() throws {
        guard !options.noUserDictionary else {
            throw ValidationError(
                "a taught word is kept in your own dictionary, which was turned off")
        }
        let directory =
            options.userDictionaryPath.map { URL(fileURLWithPath: $0) }
            ?? UserLocations.dictionaryDirectory

        let pipeline = try options.makePipeline()
        let lesson: TaughtTerms.Lesson
        switch TaughtTerms.lesson(
            heard: heard, meant: meant, knowing: pipeline.resolver.dictionary)
        {
        case .success(let accepted): lesson = accepted
        case .failure(let refusal): throw ValidationError("\(refusal)")
        }

        print("\(lesson.heard) -> \(lesson.meant)")
        if let sentence {
            print("before: \(try pipeline.run(sentence).rendered)")
            print("after:  \(try pipeline.taught(lesson).run(sentence).rendered)")
        }
        if dryRun {
            print("nothing written (--dry-run)")
            return
        }
        try TaughtTerms.add(lesson, in: directory)
        print("kept in \(TaughtTerms.file(in: directory).path)")
    }
}
