import Foundation
import SayingTypeCore
import os

/// Keeps each sentence on disk while a person has asked for that, and only then.
///
/// The one place that asks the setting before anything is written, so that the rule can be
/// tested where it is kept: with keeping off, `keep` writes nothing, whoever calls it. It
/// reads and deletes whatever the setting, because what was kept before it was switched
/// off is still the person's to see and to delete.
///
/// The work is done on the store's own queue, and what comes of it is told on the main
/// thread, to `DictationStatus` for the settings and to whoever asked.
@MainActor
package final class HistoryKeeper {

    private static let log = Logger(subsystem: "dev.sayingtype.SayingType", category: "history")

    private let settings: AppSettings
    private let status: DictationStatus
    package let store: HistoryStore

    package init(
        settings: AppSettings, status: DictationStatus,
        directory: URL = UserLocations.historyDirectory
    ) {
        self.settings = settings
        self.status = status
        store = HistoryStore(directory: directory)
    }

    /// Keeps a sentence, if keeping is on. Otherwise nothing is written.
    package func keep(_ sentence: KeptSentence) {
        guard settings.keepsHistory else { return }
        store.keep(sentence) { [weak self] result in
            Task { @MainActor [weak self] in self?.kept(result) }
        }
    }

    private func kept(_ result: Result<HistoryStore.Summary, any Error>) {
        switch result {
        case .success(let summary):
            status.keptHistory = summary
            if status.historyProblem?.hasPrefix(Self.writeProblem) == true {
                status.historyProblem = nil
            }
        case .failure(let error):
            // Which failure, and not its description, which names the folder.
            let failure = error as NSError
            Self.log.error(
                """
                a sentence could not be kept: \(failure.domain, privacy: .public) \
                \(failure.code)
                """)
            status.historyProblem = "\(Self.writeProblem)\(error.localizedDescription)"
        }
    }

    private static let writeProblem = "最近的句子沒能存下來："

    /// Reads what is kept, says how much there is, and gives the newest of it, newest
    /// first, to put back in the history: only while keeping is on.
    package func restore(
        newest limit: Int, into history: @escaping @MainActor ([KeptSentence]) -> Void
    ) {
        let restoring = settings.keepsHistory
        store.read(newest: restoring ? limit : 0) { [weak self] reading in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.status.keptHistory = reading.summary
                self.status.historyProblem = reading.problem?.description
                if reading.problem != nil {
                    // How many, and not what the system said, which may name the folder.
                    Self.log.error(
                        """
                        kept sentences: \(reading.unreadableLines) lines could not be read\
                        \(reading.unreadableLines == 0 ? ", nor the file" : "", privacy: .public)
                        """)
                }
                guard restoring, self.settings.keepsHistory else { return }
                Self.log.notice(
                    """
                    put back \(reading.sentences.count) of \(reading.summary.sentences) \
                    kept sentences
                    """)
                history(reading.sentences.reversed())
            }
        }
    }

    /// Deletes every sentence kept.
    package func deleteAll(then done: @escaping @MainActor () -> Void) {
        store.deleteAll { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let error {
                    let failure = error as NSError
                    Self.log.error(
                        """
                        the kept sentences could not be deleted: \
                        \(failure.domain, privacy: .public) \(failure.code)
                        """)
                    self.status.historyProblem = "刪不掉保留的句子：\(error.localizedDescription)"
                } else {
                    Self.log.notice("every kept sentence was deleted")
                    self.status.keptHistory = .none
                    self.status.historyProblem = nil
                }
                done()
            }
        }
    }
}
