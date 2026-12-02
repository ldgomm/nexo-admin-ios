import Combine
import Foundation

@MainActor
final class AdminCustomerImportModel: ObservableObject {
    @Published private(set) var report: AdminCustomerImportReport?
    @Published private(set) var message: String?
    @Published private(set) var loading = false
    @Published private(set) var saving = false
    @Published private(set) var ambiguous = false
    private var file: AdminCustomerImportFile?
    private var scope: APICommandContext?
    private var generation = UUID()

    func preview(allowed: Bool, origin: APICommandContext, load: () async throws -> Data,
                 read: (AdminCustomerImportFile,APICommandContext) async throws -> AdminCustomerImportReport) async {
        guard !saving else { return }
        let ticket=UUID(); generation=ticket; report=nil; file=nil; message=nil; ambiguous=false; scope=origin; loading=false
        guard allowed else { message="Full business access is required to import customers."; return }
        loading=true
        defer { if generation==ticket { loading=false } }
        do {
            let selected=try AdminCustomerImportFile(try await load())
            try Task.checkCancellation()
            guard generation==ticket else { return }
            let answer=try await read(selected,origin)
            try Task.checkCancellation()
            guard generation==ticket else { return }
            try answer.validate(selected.digest)
            file=selected; report=answer
        } catch { if generation==ticket { message=Self.message(for:error) } }
    }

    func register(confirmed: Bool, allowed: Bool, origin: APICommandContext,
                  save: (AdminCustomerImportFile,AdminCustomerImportReport,APICommandContext) async throws -> AdminCustomerImportReport) async {
        guard confirmed, !loading, !saving, let file, let review=report, review.state == .ready else { return }
        guard scope==origin && allowed else { clear(Self.message(for:AppError.forbidden)); return }
        let ticket=generation; saving=true; message=nil
        defer { if generation==ticket { saving=false } }
        do {
            let receipt=try await save(file,review,origin)
            guard generation==ticket else { return }
            try receipt.validate(file.digest)
            guard receipt.state == .registered, receipt.batchId==review.batchId, receipt.rows.map(\.line)==review.rows.map(\.line) else { throw CustomerImportFailure.invalidReport }
            report=receipt; self.file=nil; ambiguous=false
        } catch {
            guard generation==ticket else { return }
            if error is APICommandError || error as? AppError == .forbidden || error as? AppError == .unauthorized { clear(Self.message(for:error)) }
            else if let failure = error as? CustomerImportFailure, case .rejected = failure { clear(Self.message(for:failure)) }
            else { ambiguous=true; message="The receipt could not be confirmed. Retry this same file to recover the result." }
        }
    }
    func acceptReversal(_ receipt: AdminCustomerReversalReport) {
        guard let old=report, receipt.state == .reversed,
              (try? receipt.validate(batch:old.batchId,digest:old.sourceSHA256)) != nil,
              (try? receipt.verifySourceRows(old)) != nil else { return }
        report=AdminCustomerImportReport(state:.reversed,sourceSHA256:old.sourceSHA256,batchId:old.batchId,
                                         template:old.template,reviewToken:nil,rows:old.rows)
        file=nil; ambiguous=false; message=nil
    }
    private func clear(_ text: String) { report=nil; file=nil; ambiguous=false; message=text }
    private static func message(for error: Error) -> String {
        if let f=error as? CustomerImportFailure { return f.errorDescription ?? "Check the import file." }
        if error is APICommandError || error as? AppError == .unauthorized || error as? AppError == .forbidden { return "Access changed. Reopen the customer directory." }
        return "Could not open or check the selected file. Try again."
    }
}
