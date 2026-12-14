import Foundation

@MainActor
final class UpdateCheckViewModel: ObservableObject {
    @Published private(set) var updateOffer: UpdateOffer?
    /// 最新の更新確認が通信中かどうか。却下・ダウンロードページ遷移で確認を打ち切った時点で false に戻る。
    @Published private(set) var isChecking = false
    /// 実行中の更新確認。新しい確認の開始・却下・ダウンロードページ遷移でキャンセルし、重複した通信を残さない。
    private(set) var checkTask: Task<Void, Never>?

    private let updateChecker: any UpdateChecking
    private let settings: any AppSettingsProviding
    private let systemActions: any SystemActionPerforming
    private var hasCheckedOnLaunch = false
    /// キャンセルが間に合わず完了した古い確認や、却下後に完了した確認の結果を捨てるための世代。
    private var checkGeneration = 0

    init(
        updateChecker: any UpdateChecking,
        settings: any AppSettingsProviding,
        systemActions: any SystemActionPerforming
    ) {
        self.updateChecker = updateChecker
        self.settings = settings
        self.systemActions = systemActions
    }

    func checkOnLaunch() {
        guard !hasCheckedOnLaunch, settings.updateCheckEnabled else { return }
        hasCheckedOnLaunch = true
        startCheck()
    }

    /// メニューからの手動確認。起動時フラグに関係なく常にチェックする。
    func checkNow() {
        startCheck()
    }

    func dismissUpdateOffer() {
        invalidateInFlightCheck()
        isChecking = false
        updateOffer = nil
    }

    func openDownloadPage() {
        guard let downloadURL = updateOffer?.downloadURL else { return }
        systemActions.open(downloadURL)
        dismissUpdateOffer()
    }

    private func startCheck() {
        invalidateInFlightCheck()
        let generation = checkGeneration
        isChecking = true
        checkTask = Task {
            let offer = await updateChecker.checkForUpdate()
            // キャンセル済み、または後続の確認・却下で世代が進んだ結果は反映しない。
            guard !Task.isCancelled, generation == checkGeneration else { return }
            checkTask = nil
            isChecking = false
            updateOffer = offer
        }
    }

    /// 実行中の確認をキャンセルし、世代を進めてキャンセル前に完了した結果も無効化する。
    private func invalidateInFlightCheck() {
        checkTask?.cancel()
        checkTask = nil
        checkGeneration += 1
    }
}
