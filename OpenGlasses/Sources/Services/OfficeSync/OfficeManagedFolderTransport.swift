import Foundation

/// The seam between the app and the managed office folders (Contracts/office-folders.md): the
/// `control` folder this phone only receives and the `records` folder it only sends. Each method
/// mirrors one function of the gomobile package `mobilecore` and returns exactly the text that
/// function returns. Verifying a managed job against the binding, committing its bytes and the
/// outbound guard live behind it, in Go; the trust chain, the technician's review and the phone
/// application key stay on the Swift side.
///
/// The app's implementation is `OfficeManagedFolderMobilecoreTransport`, in the opt-in office
/// transport build only. Tests drive it through an in-memory one.
protocol OfficeManagedFolderTransport: Sendable {
    /// `StartManagedOfficeFolders`: opens the pinned managed connection with the two folders the
    /// binding calls for. `bindingJSON` is a closed object with `organizationID`, `enrolmentID`,
    /// `officeID`, `generation`, `officeTransportID`, `officeApplicationKey`,
    /// `phoneApplicationKey`, `profileID`, `bindingSHA256` and `administratorKey` (the keys
    /// standard base64; the last three are what check-in, renewal and removal are read against).
    /// The transport verifies none of that chain: only
    /// `OfficePairingService.openFoldersWithApprovedOffice` may call this, with a binding it has
    /// rechecked at that moment.
    func startFolders(bindingJSON: String, policy: String, lanHint: String) async throws

    /// `ManagedJobsPending`: the jobs this phone has verified and committed and not yet given a
    /// receipt for, as a JSON array of `OfficeManagedFolders.PendingJob`.
    func pendingJobs() async throws -> String

    /// `ManagedJobFile`: the committed job-file bytes of one managed job, standard base64.
    /// Committing a job is not accepting it.
    func jobFile(messageID: String) async throws -> String

    /// `PublishManagedJobReceipt`: publishes the receipt for one committed job. `signatureBase64`
    /// is the phone application key's signature over the receipt domain followed by the receipt
    /// payload `pendingJobs` gave. A signature that is not this phone's publishes nothing.
    func publishReceipt(messageID: String, signatureBase64: String) async throws

    /// `ManagedCheckInPending`: what the office has put in `control/checkin/` and
    /// `control/removal/` that reads as its own message under the binding handed over, as a JSON
    /// `OfficeManagedFolders.CheckInPending`. Listing is not acting: each is verified again here
    /// before anything is answered, committed or revoked.
    func checkInPending() async throws -> String

    /// `ManagedCheckInPayload`: the exact bytes (standard base64) of the check-in that answers
    /// the live challenge, for the phone application key to sign. Asking again for the same
    /// challenge returns the same bytes, with the same nonce.
    func checkInPayload(challengeID: String, leaseRenewBy: Int64, appVersion: String,
                        appBuild: String) async throws -> String

    /// `PublishManagedCheckIn`: publishes the check-in at `records/checkin/` and returns the
    /// exact envelope published. A signature that is not this phone's publishes nothing.
    func checkInPayload(challengeID: String, leaseRenewBy: Int64, appVersion: String,
                        appBuild: String, fsmDirect: OfficeCheckIn.FSMDirect?) async throws -> String
    func publishCheckIn(challengeID: String, signatureBase64: String) async throws -> String

    /// `ManagedRemovalReceiptPayload`: the exact bytes (standard base64) of the receipt for a
    /// removal, for the phone application key to sign. `actedAt` is when the enrolment was marked
    /// revoked; asking again returns the same bytes.
    func removalReceiptPayload(removalID: String, actedAt: Int64) async throws -> String

    /// `PublishManagedRemovalReceipt`: publishes the receipt at `records/removal/` and returns
    /// the exact envelope published.
    func publishRemovalReceipt(removalID: String, signatureBase64: String) async throws -> String

    /// `PublishManagedReport`: publishes one report at `records/reports/` with the record and the
    /// manifest it names, and returns the exact envelope published. Each argument is standard
    /// base64. The transport checks all of it as the office will; publishing the same report again
    /// returns the envelope already there.
    func publishReport(payloadBase64: String, signatureBase64: String, recordBase64: String,
                       manifestBase64: String) async throws -> String

    /// `PublishManagedReportAttachment`: publishes one attachment a published report names, at
    /// `records/attachments/<sha256>`, from a file in the app's own storage that holds exactly the
    /// bytes the manifest gave.
    func publishReportAttachment(sha256: String, path: String) async throws

    /// `ManagedReportReceipts`: the office's receipts for the reports this phone has published,
    /// as a JSON array of `OfficeManagedFolders.ReportReceipt`. Listing is not acting.
    func reportReceipts() async throws -> String

    /// `WithdrawManagedReport`: takes a published report out of `records`, with the files no
    /// other published report names.
    func withdrawReport(reportID: String) async throws

    /// `ManagedBulkPending`: the publisher grants and manual assignments in `control` that read
    /// as their own messages for this phone, as a JSON `OfficeManagedFolders.BulkPending`.
    func bulkPending() async throws -> String

    /// `SetManagedBulkWanted`: exactly which files the `bulk` folder may take, as a JSON array of
    /// `{kind, sha256, bytes}`. It replaces what was asked for before; everything else there
    /// stays ignored.
    func setBulkWanted(_ wantedJSON: String) async throws

    /// `ManagedBulkStatus`: where each wanted file is, as a JSON array of
    /// `OfficeManagedFolders.BulkStatus`.
    func bulkStatus() async throws -> String

    /// `ManagedBulkFile`: the private path of a wanted file that is ready — a copy whose size and
    /// digest were checked, outside every shared folder.
    func bulkFile(sha256: String) async throws -> String

    /// `SetManagedBulkPaused`: pauses or resumes the `bulk` folder. It starts paused.
    func setBulkPaused(_ paused: Bool) async throws

    /// `ManagedAssignmentReceiptPayload`: the exact bytes (standard base64) of the receipt for a
    /// manual assignment and outcome, for the phone application key to sign.
    func assignmentReceiptPayload(assignmentID: String, outcome: String, at: Int64) async throws -> String

    /// `PublishManagedAssignmentReceipt`: publishes that receipt at `records/assignments/` and
    /// returns the exact envelope published.
    func publishAssignmentReceipt(assignmentID: String, outcome: String,
                                  signatureBase64: String) async throws -> String

    /// `ManagedJobUpdatesPending`: the job updates in `control` that read as their own messages
    /// for this phone now, as a JSON array of `OfficeManagedFolders.PendingEnvelope`.
    func jobUpdatesPending() async throws -> String

    /// `ManagedJobUpdateReceiptPayload`: the exact bytes (standard base64) of the receipt for one
    /// job update, for the phone application key to sign.
    func jobUpdateReceiptPayload(updateID: String, jobState: String, at: Int64) async throws -> String

    /// `PublishManagedJobUpdateReceipt`: publishes that receipt at `records/updates/` and returns
    /// the exact envelope published.
    func publishJobUpdateReceipt(updateID: String, signatureBase64: String) async throws -> String

    /// `ManagedDayRunsPending`: the day runs in `control` that read as their own messages for
    /// this phone now, as a JSON array of `OfficeManagedFolders.PendingEnvelope`.
    func dayRunsPending() async throws -> String

    /// `ManagedDayRunReceiptPayload`: the exact bytes (standard base64) of the receipt for one
    /// day run, for the phone application key to sign. `standing` is `current` or `superseded`.
    func dayRunReceiptPayload(runID: String, standing: String, at: Int64) async throws -> String

    /// `PublishManagedDayRunReceipt`: publishes that receipt at `records/runs/` and returns the
    /// exact envelope published.
    func publishDayRunReceipt(runID: String, signatureBase64: String) async throws -> String

    /// `PublishManagedRecordingManifest`: publishes a sealed recorded-job bundle's manifest at
    /// `records/recordings/<bundleID>/` with the timeline and transcript it lists, and returns
    /// the exact envelope published. The payload is the manifest's one spelling and the
    /// signature the phone application key's over it, each standard base64; the two paths are
    /// files in the app's own storage. The same manifest again publishes nothing new.
    func publishRecordingManifest(payloadBase64: String, signatureBase64: String, timelinePath: String,
                                  transcriptPath: String) async throws -> String

    /// `PublishManagedRecordingChunk`: publishes one media chunk a published manifest lists, from
    /// a file in the app's own storage that holds exactly that chunk.
    func publishRecordingChunk(bundleID: String, sha256: String, path: String) async throws

    /// `ManagedRecordingProgress`: how much of a published bundle is in `records` and how much of
    /// that the office no longer needs, as a JSON `OfficeManagedFolders.RecordingProgress`.
    /// Progress, never acknowledgement.
    func recordingProgress(bundleID: String) async throws -> String

    /// `ManagedRecordingStatuses`: what the office has said about the bundles this phone has
    /// published, as a JSON array of `OfficeManagedFolders.RecordingStatus`. Listing is not acting.
    func recordingStatuses() async throws -> String

    /// `WithdrawManagedRecording`: takes a published bundle out of `records`. Without `forget`
    /// the office's later statuses for it are still listed; with it the bundle is gone altogether.
    func withdrawRecording(bundleID: String, forget: Bool) async throws

    /// `Stop`: closes the connection and its folders. What was committed stays committed.
    func stop() async
}

/// What the transport's JSON answers mean on the phone. Decoding only.
enum OfficeManagedFolders {
    /// A committed job that has no published receipt yet.
    struct PendingJob: Decodable, Equatable, Sendable {
        let messageID: String
        let sequence: Int64
        let jobSHA256: String
        /// The exact bytes to sign with the phone application key, standard base64. The signature
        /// is over the receipt domain followed by these bytes.
        let receiptPayload: String
    }

    /// One file from `control`, as the transport read it.
    struct PendingEnvelope: Decodable, Equatable, Sendable {
        /// The identifier in the file's name: a challenge's or a removal's.
        let id: String
        /// The exact bytes of the file, standard base64.
        let envelope: String
    }

    /// What has arrived for check-in, renewal and removal.
    struct CheckInPending: Decodable, Equatable, Sendable {
        let challenges: [PendingEnvelope]
        let results: [PendingEnvelope]
        let removals: [PendingEnvelope]
    }

    /// One receipt from `control/receipts/`, as the transport read it.
    struct ReportReceipt: Decodable, Equatable, Sendable {
        let reportID: String
        /// The word in the file's name: `pending`, `record` or `full`.
        let stage: String
        /// The exact bytes of the file, standard base64.
        let envelope: String
    }

    /// What has arrived for bulk content: grants and assignments.
    struct BulkPending: Decodable, Equatable, Sendable {
        let grants: [PendingEnvelope]
        let assignments: [PendingEnvelope]
    }

    /// Where one wanted file is: `ready`, `offered` or `waiting`.
    struct BulkStatus: Decodable, Equatable, Sendable {
        let kind: String
        let sha256: String
        let state: String
    }

    enum DecodingFailure: Error, Equatable {
        case malformed
    }

    static func decodePending(_ json: String) throws -> [PendingJob] {
        guard let pending = try? JSONDecoder().decode([PendingJob].self, from: Data(json.utf8)) else {
            throw DecodingFailure.malformed
        }
        return pending
    }

    static func decodeBulkPending(_ json: String) throws -> BulkPending {
        guard let pending = try? JSONDecoder().decode(BulkPending.self, from: Data(json.utf8)) else {
            throw DecodingFailure.malformed
        }
        return pending
    }

    /// How far a published bundle has gone, as the transport counts it.
    struct RecordingProgress: Decodable, Equatable, Sendable {
        let bundleID: String
        let totalBytes: Int64
        let publishedBytes: Int64
        /// Bytes in published files the office no longer needs.
        let servedBytes: Int64
        /// Every listed file is published and the office needs none. Not the office's receipt.
        let allServed: Bool
    }

    /// One status file from `control/recordings/`, as the transport read it.
    struct RecordingStatus: Decodable, Equatable, Sendable {
        let bundleID: String
        /// The word in the file's name.
        let status: String
        /// The exact bytes of the file, standard base64.
        let envelope: String
    }

    static func decodeRecordingProgress(_ json: String) throws -> RecordingProgress {
        guard let progress = try? JSONDecoder().decode(RecordingProgress.self, from: Data(json.utf8)) else {
            throw DecodingFailure.malformed
        }
        return progress
    }

    static func decodeRecordingStatuses(_ json: String) throws -> [RecordingStatus] {
        guard let statuses = try? JSONDecoder().decode([RecordingStatus].self, from: Data(json.utf8)) else {
            throw DecodingFailure.malformed
        }
        return statuses
    }

    static func decodeUpdatesPending(_ json: String) throws -> [PendingEnvelope] {
        guard let pending = try? JSONDecoder().decode([PendingEnvelope].self, from: Data(json.utf8)) else {
            throw DecodingFailure.malformed
        }
        return pending
    }

    static func decodeBulkStatus(_ json: String) throws -> [BulkStatus] {
        guard let status = try? JSONDecoder().decode([BulkStatus].self, from: Data(json.utf8)) else {
            throw DecodingFailure.malformed
        }
        return status
    }

    static func decodeReportReceipts(_ json: String) throws -> [ReportReceipt] {
        guard let receipts = try? JSONDecoder().decode([ReportReceipt].self, from: Data(json.utf8)) else {
            throw DecodingFailure.malformed
        }
        return receipts
    }

    static func decodeCheckInPending(_ json: String) throws -> CheckInPending {
        guard let pending = try? JSONDecoder().decode(CheckInPending.self, from: Data(json.utf8)) else {
            throw DecodingFailure.malformed
        }
        return pending
    }
}


extension OfficeManagedFolderTransport {
    func checkInPayload(challengeID: String, leaseRenewBy: Int64, appVersion: String,
                        appBuild: String, fsmDirect: OfficeCheckIn.FSMDirect?) async throws -> String {
        try await checkInPayload(challengeID: challengeID, leaseRenewBy: leaseRenewBy, appVersion: appVersion, appBuild: appBuild)
    }
}
