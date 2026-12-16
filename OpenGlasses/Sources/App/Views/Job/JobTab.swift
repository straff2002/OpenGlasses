import Combine
import SwiftUI

/// Where a technician goes to see their jobs (Plan FO P2; a list since Plan HC).
///
/// The thing a service technician thinks in is *the job*, and until now the job was invisible
/// unless you asked the assistant about it out loud. This tab gives it a home: every job on the
/// phone — the one open, the ones scheduled, the ones finished with what is still owed on them —
/// and, pushed over that list, one job's own page: what number it is filed under, how long it has
/// been running, which machine it is on, what was recommended and decided, and when it is over,
/// its record and Send report.
///
/// **It is not a second chat surface.** The Voice tab stays the way work is captured and the
/// capsule stays primary; there is no wake-word row here (that lives in Field Assist settings,
/// beside the two settings that actually govern it). What this adds is buttons for the moments
/// voice fails: a plant room with a compressor running, a customer standing over the technician's
/// shoulder, a job number the recogniser has now misheard twice.
struct JobTab: View {
    @EnvironmentObject private var appState: AppState
    var embedded = false
    var focusesEvidence = false

    var body: some View {
        // The flow publishes the change-of-unit question and the debrief; the send service
        // publishes the queue. `AppState` does not republish its children, so the content view
        // observes both directly.
        JobTabContent(appState: appState, flow: appState.guidedJobFlow, sends: appState.jobSends,
                      upcoming: appState.upcomingJobs, embedded: embedded,
                      focusesEvidence: focusesEvidence)
        // Plan MB: a tab root, so a crash on it names it.
        .diagnosticScreen()
    }
}

private struct JobTabContent: View {
    @ObservedObject var appState: AppState
    @ObservedObject var flow: GuidedJobFlow
    @ObservedObject var sends: JobSendService
    /// Jobs ahead (Plan FO P3c). Observed here because a job file accepted from Mail, or a job
    /// said out loud, has to appear on this screen without a navigation.
    @ObservedObject var upcoming: UpcomingJobStore
    @ObservedObject var workizDeliveries: WorkizSyncSink
    /// Parts for the business's own stock system (Plan MM P4): their states on each row, and the
    /// parts step before a close.
    @ObservedObject var stockParts: StockSystemPartsUsed
    @EnvironmentObject private var strip: TabStripModel
    @StateObject private var sessions = FieldSessionService.shared
    /// The list's facts, composed (Plan HC).
    @StateObject private var feed: JobListFeed
    @State private var addingUpcoming = false
    let embedded: Bool
    let focusesEvidence: Bool

    init(appState: AppState, flow: GuidedJobFlow, sends: JobSendService, upcoming: UpcomingJobStore,
         embedded: Bool, focusesEvidence: Bool) {
        self.appState = appState
        self.flow = flow
        self.sends = sends
        self.upcoming = upcoming
        workizDeliveries = appState.workizSink
        stockParts = appState.stockParts
        self.embedded = embedded
        self.focusesEvidence = focusesEvidence
        _path = State(initialValue: embedded ? [.currentJob] : [])
        _feed = StateObject(wrappedValue: JobListFeed(
            sessions: .shared, flow: flow, upcoming: upcoming, sends: sends,
            // A recording not yet with the office is flagged on its job's row (Plan HE).
            recordings: { [weak appState] in appState?.owedRecordings() ?? [] },
            recordingChanges: appState.owedRecordingChanges,
            // An update from the office not yet opened is marked on its job's row.
            newUpdates: { [weak appState] in appState?.officeJobUpdates?.unopenedByJob ?? [:] },
            updateChanges: appState.officeJobUpdates?.$entries.map { _ in () }.eraseToAnyPublisher()
                ?? Empty().eraseToAnyPublisher()))
    }

    @State private var path: [JobRoute] = []
    /// The number being typed, either to start a job with or to record on the open one.
    @State private var typedReference = ""
    /// Which vaults a new job may use (Plan NN). Observed because an import, a company vault
    /// arriving or a choice made elsewhere changes what New job shows.
    @ObservedObject private var jobVaults = JobVaults.shared
    @ObservedObject private var orgProfile = OrgProfileManager.shared
    /// The vault picked for the next job alone. Never stored, and gone once that job starts.
    @State private var jobVault: String?
    @State private var choosingVault = false
    /// Start job asked for the vault, so choosing one carries on and starts it.
    @State private var startsAfterChoosing = false
    /// The site chosen on New job, waiting for Start job (Plan MD).
    @State private var sitePick: NewJobSitePick?
    @State private var search = ""
    /// A link that could not land on the job it named (Plan HC).
    @State private var notice: String?
    /// "Add new job" with a job open: the question (Plan HC).
    @State private var openJobPrompt: OpenJobPrompt?
    /// "Finish Job 1005…" was the answer: begin the close once the job's page is up.
    @State private var closeWhenShown = false
    /// The read-back, on screen as well as in the ear — a technician confirms what they can see.
    @State private var readBack: [String]?
    /// Raised by "Start a separate chat", never by a view body: the flow writes the question into
    /// the audit log as it produces it.
    @State private var leaveThread: JobTabModel.ThreadQuestionCard?
    @State private var confirmingClose = false
    /// The parts step, before a close whose job has parts waiting for the stock system (Plan MM P4).
    @State private var partsStep: String?
    /// Jobs whose parts step was answered on this close, so it is shown once.
    @State private var partsAnswered: Set<String> = []
    /// Non-nil while the evidence review is in front of the technician (Plan FO P2a). It holds the
    /// selection being edited, so nothing is written onto the session until they finish.
    @State private var reviewingEvidence: EvidenceSelection?
    /// The customer sign-off step, once the evidence has been decided and before the job closes
    /// (Plan FO P2c). It carries the summary the customer will be shown and the evidence decision
    /// that is waiting on it, so nothing is written onto the session until the job actually closes.
    @State private var signOffStep: SignOffStep?
    /// The step waiting for the evidence review to finish getting out of the way. Two sheets
    /// raised in one runloop turn is how the second one silently never appears, so the review's
    /// dismissal is what promotes this into `signOffStep`.
    @State private var pendingSignOff: SignOffStep?
    @State private var problem: String?
    /// Re-read on a timer rather than every frame — see `JobClock`.
    @State private var clock = Date()

    private var model: JobTabModel { JobTabModel(host: sessions, flow: flow, pickedVaultId: pickedVault) }

    /// The vault picked for this job, while this phone still offers it.
    private var pickedVault: String? { jobVault.flatMap { jobVaults.decision().allows($0) ? $0 : nil } }

    /// The staged sends, when there are any (Plan FO P3b).
    ///
    /// Read fresh each pass rather than held: a send asked for in the car lands in the queue while
    /// this screen may already be up, and the card has to appear without a navigation.
    private var sendCard: JobSendQueueSection? {
        guard let headline = sends.cardHeadline else { return nil }
        return JobSendQueueSection(
            entries: sends.staged,
            headline: headline,
            onSend: { sends.present($0) },
            onSendAll: { _ = sends.sendAll() },
            onCancel: { sends.cancel(id: $0.id) })
    }

    /// Where a stop on the office's run is on this phone: the open job, or a job ahead.
    private func dayRunRoute(_ stop: OfficeDayRun.Stop) -> JobRoute? {
        if sessions.activeSession?.jobFile?.identity?.jobID == stop.jobID { return .currentJob }
        return upcoming.jobs.first { $0.provenance?.identity?.jobID == stop.jobID }.map { .upcomingJob(id: $0.id) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            JobListView(list: feed.list,
                        sendCard: sendCard,
                        dayRun: appState.officeDayRuns.map { runs in
                            OfficeDayRunSection(service: runs, route: dayRunRoute, onOpen: { path.append($0) })
                        },
                        notice: $notice,
                        search: $search,
                        openJobPrompt: $openJobPrompt,
                        onOpen: { path.append($0) },
                        showsVanStock: !Config.organizationForbidsVanStock,
                        showsRecordExperience: appState.experienceRecorder.verdict.isOffered,
                        onAdd: addNewJob,
                        onAnswer: answer,
                        transcriptDays: appState.reportActivityDays,
                        onExportDay: exportDay,
                        onReportDay: { appState.openReport(.day($0)) },
                        onSendToday: { appState.openReport(.day(Date())) },
                        deliveryStatus: { route in
                            var lines: [String] = []
                            switch route {
                            case .pastJob(let id):
                                if let status = workizDeliveries.statusLine(sessionID: id) { lines.append(status) }
                                lines += stockParts.rowLines(for: .job(id))
                            case .currentJob:
                                if let id = sessions.activeSession?.id { lines += stockParts.rowLines(for: .job(id)) }
                            default:
                                break
                            }
                            return lines.isEmpty ? nil : lines.joined(separator: "\n")
                        }, workizStatus: WorkizJobsStatus(controller: appState.workiz, store: upcoming))
                .refreshable { await appState.workiz.refresh(force: true) }
                .task { await appState.workiz.refresh() }
                .navigationTitle("Jobs")
                .navigationDestination(for: JobRoute.self) { route in
                    destination(route)
                }
        }
        .onChange(of: search) { _, query in feed.query = query }
        // The bottom strip (Plan KY): New job, or Open job while one is open — on the list only.
        // The panel embedded in the workspace is not the tab, and reports nothing.
        .onChange(of: path.isEmpty, initial: true) { _, atList in
            if !embedded { strip.facts.jobsAtRoot = atList }
        }
        // A link from elsewhere — the job-day card, a notification, the Field Assist tab — lands
        // here, against what is on the phone now (`JobListRouting`).
        .onAppear { if !embedded { takeRequest() } }
        .onChange(of: appState.jobListRequest) { _, _ in
            if !embedded { takeRequest() }
        }
        .onChange(of: focusesEvidence) { _, focus in
            if embedded && focus { path = [.currentJob] }
        }
        // The elapsed line is minute-grained, so it is re-read on the minute rather than on every
        // published change. A VoiceOver user focused on the row hears a value that settles.
        .onReceive(JobClock.tick) { clock = $0 }
        .jobVaultPicker(isPresented: $choosingVault) { id in
            // A documented site belongs to the vault it was chosen from.
            if id != pickedVault, sitePick?.siteDocumentId != nil { sitePick = nil }
            // Made the default, it needs no pick of its own.
            jobVault = id == jobVaults.settledVaultId ? nil : id
            if startsAfterChoosing { startJob(vaultId: id) }
        }
        // The pick was for one job, whichever way that job started.
        .onChange(of: sessions.activeSession?.id) { _, id in if id != nil { jobVault = nil } }
        .sheet(isPresented: $addingUpcoming) {
            AddUpcomingJobView { job in _ = flow.addUpcomingJob(job) }
        }
        .sheet(isPresented: Binding(get: { readBack != nil }, set: { if !$0 { readBack = nil } })) {
            ReadBackSheet(lines: readBack ?? []) { readBack = nil }
        }
        // The parts step (Plan MM P4): the job's parts for the stock system, read back with a
        // stepper each and one Send, before the close carries on as it always has.
        .sheet(isPresented: Binding(get: { partsStep != nil }, set: { shown in
                   // Swiped away is Not now: the parts stay on the job, and the close carries on.
                   if !shown, let id = partsStep { partsAnswered.insert(id); partsStep = nil }
               }),
               onDismiss: { startClosing() }) {
            if let id = partsStep {
                StockSystemPartsSendSheet(parts: stockParts, scope: .job(id),
                                          jobNumber: sessions.activeSession?.jobReference) {
                    partsAnswered.insert(id)
                    partsStep = nil
                }
            }
        }
        // A job with no photos on it closes the way it always has: one question, one tap.
        .confirmationDialog("Close this job?", isPresented: $confirmingClose, titleVisibility: .visible) {
            Button("Close job", role: .destructive) { beginSignOff(evidence: nil) }
            Button("Keep working", role: .cancel) {}
        } message: {
            Text("Time stops, the record is finished, and the job's conversation is closed with it. You can still send the report afterwards.")
        }
        // A job that took photos gets the review first — it carries the same warning in its
        // footer, so the confirmation is not asked twice.
        .sheet(isPresented: Binding(get: { reviewingEvidence != nil },
                                    set: { if !$0 { reviewingEvidence = nil } }),
               onDismiss: {
                   if let waiting = pendingSignOff {
                       pendingSignOff = nil
                       signOffStep = waiting
                   }
               }) {
            if let review = model.evidenceReview {
                JobEvidenceReviewView(
                    review: review,
                    // The sheet is only up while there is one, so the fallback is never reached;
                    // it is here because a `Binding` cannot be optional.
                    selection: Binding(get: { reviewingEvidence ?? model.evidenceSelection() },
                                       set: { reviewingEvidence = $0
                                              flow.updateEvidenceReview(selection: $0) }),
                    onReadOutLoud: { Task { await flow.readEvidenceOutLoud() } },
                    onClose: { beginSignOff(evidence: reviewingEvidence?.confirmed()) },
                    onSkip: { beginSignOff(evidence: EvidenceSelection.skipped()) },
                    onShare: {
                        appState.presentEvidenceShare(
                            review.shareURLs(for: reviewingEvidence ?? model.evidenceSelection()))
                    },
                    onCancel: { endReview() })
                // The spoken half of the same step. The flow owns it, because the flow is where an
                // utterance is offered to the app before the model sees it — so "include all" is
                // app behaviour rather than something the model has to be trusted to understand.
                .onAppear {
                    flow.beginEvidenceReview(
                        selection: reviewingEvidence ?? model.evidenceSelection(),
                        items: review.items)
                }
                .onChange(of: flow.evidenceReview) { _, spoken in
                    guard let spoken else { return }
                    reviewingEvidence = spoken.selection
                    // "Include all", "skip photos" and the end of the read-out all settle the
                    // answer, and the answer is what closes the job.
                    if spoken.isSettled { beginSignOff(evidence: spoken.outcome) }
                }
            }
        }
        // The technician's step: what the customer would be asked to agree to, and the three
        // answers — hand the phone over, record a decline, or close with nothing signed. The
        // customer's own screen is presented from inside it.
        .sheet(item: $signOffStep) { step in
            JobSignOffStepView(
                summaryLines: step.lines,
                jobNumber: step.jobNumber,
                dateLine: step.dateLine,
                organisationName: Config.organizationDisplayName,
                required: model.signOffRequired,
                onSignOff: { signOff, png, strokes in
                    model.recordSignOff(signOff, pngData: png, strokeData: strokes)
                    closeJob(evidence: step.evidence)
                },
                onDeclined: { reason in
                    model.recordSignOff(CustomerSignOff(
                        customerName: "", method: .declined, declinedReason: reason,
                        summaryLines: step.lines))
                    closeJob(evidence: step.evidence)
                },
                onSkip: { closeJob(evidence: step.evidence) },
                onCancelledHandOver: { model.signOffCancelled(sessionId: nil) },
                onCancel: { signOffStep = nil })
        }
        .alert("That didn't work", isPresented: Binding(get: { problem != nil },
                                                        set: { if !$0 { problem = nil } })) {
            Button("OK") { problem = nil }
        } message: {
            Text(problem ?? "")
        }
    }

    // MARK: - Pages

    @ViewBuilder
    private func destination(_ route: JobRoute) -> some View {
        switch route {
        case .currentJob:
            currentJobPage
        case .pastJob(let id):
            PastJobView(sessionId: id, model: model,
                        onOpenTranscript: { path.append(.transcript(threadId: $0)) })
                .safeAreaInset(edge: .bottom) {
                    StockSystemJobPartsCard(parts: stockParts, sessionID: id, jobNumber: nil)
                }
        case .transcript(let id):
            JobTranscriptView(threadId: id)
        case .upcomingJob(let id):
            UpcomingJobView(store: upcoming, flow: flow, jobId: id,
                            jobOpen: model.state.active != nil,
                            // Started: this page is the job now, and Back is still the list.
                            onStarted: { _ in path = [.currentJob] })
        case .vanStock:
            VanStockView(store: .shared, stockSystem: appState.stockSystem, clinicWorkbook: appState.clinicWorkbook,
                         countRequested: $appState.stockCountRequested,
                         onOpen: { path.append(.vanStockItem(id: $0)) })
        case .vanStockItem(let id):
            VanStockItemView(store: .shared, itemID: id)
        case .recordExperience, .recordSite:
            ExperienceRecorderView(recorder: appState.experienceRecorder, store: .shared,
                                   openJob: model.state.active.map { $0.jobNumber.map { String(localized: "Job \($0)") }
                                       ?? String(localized: "Open job") },
                                   initialKind: ExperienceRecordingEntry.kind(for: route) ?? .experience)
        }
    }

    /// The open job, or — with none open — the page that starts one. One page for both, so Start
    /// turns it into the job in place, as the tab always did.
    @ViewBuilder
    private var currentJobPage: some View {
        switch model.state {
        case .noJob(let empty):
            NewJobView(empty: empty, typedReference: $typedReference, sitePick: $sitePick,
                       siteChoices: model.siteChoices(upcoming: upcoming.jobs),
                       documentedSites: model.documentedSiteChoices(),
                       vaultIsForThisJob: pickedVault != nil,
                       onChooseVault: { chooseVault(thenStart: false) },
                       onStart: { startJob() }, onSchedule: { addingUpcoming = true })
                .navigationTitle("New job")
                .navigationBarTitleDisplayMode(.inline)
        case .running(let job), .paused(let job):
            ActiveJobView(job: job, model: model,
                          typedReference: $typedReference,
                          leaveThread: $leaveThread,
                          unitQuestion: model.unitQuestion,
                          evidence: model.evidenceReview,
                          evidenceSelection: liveSelection,
                          onAnswerUnit: { action in Task { await model.answer(action) } },
                          onPauseResume: pauseOrResume,
                          onAddPhoto: addPhoto,
                          clips: appState.jobClips,
                          onRecordClip: recordClip,
                          onStopClip: stopClip,
                          onSharePhotos: shareSelectedPhotos,
                          onOpenPrivacySettings: { appState.requestedTab = .settings },
                          onOpenConversation: openConversation,
                          onReadBack: readBackTheJob,
                          onClose: startClosing,
                          focusesEvidence: focusesEvidence,
                          sendCard: sendCard,
                          onSendToday: { appState.openReport(.day(Date())) })
                .navigationTitle(job.jobNumber.map { String(localized: "Job \($0)") } ?? String(localized: "Open job"))
                .navigationBarTitleDisplayMode(.inline)
                // "Finish Job 1005…" from the open-job question: the job's own close, once its
                // page is up — the same confirmation, review and sign-off as its Close job button.
                .task {
                    guard closeWhenShown else { return }
                    closeWhenShown = false
                    try? await Task.sleep(for: .milliseconds(400))
                    startClosing()
                }
        }
    }

    // MARK: - The list's own actions

    /// Take a request another surface left for this tab, and land where it means (Plan HC).
    private func takeRequest() {
        guard let request = appState.jobListRequest else { return }
        appState.jobListRequest = nil
        var facts = feed.routingFacts
        facts.showsStock = !Config.organizationForbidsVanStock
        let outcome = JobListRouting.resolve(request, facts)
        path = outcome.path
        notice = outcome.notice
        openJobPrompt = outcome.prompt
        // The stock screen takes this when it appears and decides against its list.
        if outcome.opensStockCount { appState.stockCountRequested = true }
    }

    /// Add new job: the start page, or — with a job open — the question (`JobListAdd`).
    private func addNewJob() {
        notice = nil
        switch JobListAdd.decide(openJobLabel: feed.routingFacts.openJobLabel,
                                 openJobPaused: feed.routingFacts.openJobPaused) {
        case .startNew: path = [.currentJob]
        case .jobOpen(let prompt): openJobPrompt = prompt
        }
    }

    private func answer(_ answer: OpenJobPrompt.Answer) {
        openJobPrompt = nil
        let step = OpenJobPrompt.step(answer)
        closeWhenShown = step.beginsClose
        if !step.path.isEmpty { path = step.path }
        if step.schedules { addingUpcoming = true }
    }

    // MARK: - Actions

    private func chooseVault(thenStart: Bool) {
        startsAfterChoosing = thenStart
        choosingVault = true
    }

    /// `vaultId` is the one just chosen: the picked vault's state isn't read back in the same pass.
    private func startJob(vaultId: String? = nil) {
        let model = JobTabModel(host: sessions, flow: flow, pickedVaultId: vaultId ?? pickedVault)
        // Several vaults and no default: ask which, then carry on (Plan NN §3).
        if case .noJob(let empty) = model.state, empty.mustChoose {
            return chooseVault(thenStart: true)
        }
        let pick = sitePick
        // Today's job, read before it starts: starting takes it off Scheduled (Plan MD §2).
        let ahead = pick?.upcomingJobId.flatMap { upcoming.job(id: $0) }
        do {
            try model.startJob(jobReference: typedReference, site: pick)
            typedReference = ""
            sitePick = nil
            if let ahead {
                // The started line, then the office's warnings — said once, as Scheduled's Start
                // says them (Plan HU P3).
                let spoken = flow.startLines(for: ahead).joined(separator: " ")
                Task { await appState.speechService.speak(spoken, source: .job) }
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    private func pauseOrResume() {
        do { _ = try model.pauseOrResume() } catch { problem = error.localizedDescription }
    }

    /// The selection the open job's Photos section draws against. Read fresh each time rather than
    /// held: a photo taken while this screen is up has to appear on it.
    private var liveSelection: Binding<EvidenceSelection> {
        Binding(get: { model.evidenceSelection() },
                set: { model.applyEvidenceSelection($0) })
    }

    /// Closing a job that took photos asks which of them go out first; one that took none closes
    /// the way it always has.
    private func startClosing() {
        // Parts waiting for the stock system are read back first, once per close (Plan MM P4).
        if let id = sessions.activeSession?.id, !partsAnswered.contains(id),
           stockParts.question(for: .job(id)) != nil {
            partsStep = id
            return
        }
        guard let review = model.evidenceReview, !review.isEmpty else {
            confirmingClose = true
            return
        }
        reviewingEvidence = model.evidenceSelection()
    }

    private func addPhoto(_ origin: JobMediaItem.Origin, _ data: Data) {
        let outcome = appState.jobPhotoEvidence.attach(imageData: data, origin: origin)
        if let trouble = outcome.problem { problem = trouble }
    }

    /// Start a clip from the button. The refusal is shown rather than swallowed: a record button
    /// that does nothing when the glasses are asleep is the defect this phase is here to avoid.
    private func recordClip() {
        // Plan GB P4: the button brings the glasses stream up itself, like `record_clip` does.
        Task {
            if case .failure(let refusal) = await appState.startJobClipClaimingStream() {
                problem = refusal.spoken
            }
        }
    }

    private func stopClip() {
        Task {
            let finished = await appState.stopJobClip()
            if finished == nil { problem = String(localized: "The clip stopped, but nothing could be saved.") }
        }
    }

    private func shareSelectedPhotos() {
        guard let review = model.evidenceReview else { return }
        appState.presentEvidenceShare(review.shareURLs(for: model.evidenceSelection()))
    }

    /// Put the review away without closing the job — and stop the flow listening for "yes".
    private func endReview() {
        reviewingEvidence = nil
        flow.endEvidenceReview()
    }

    /// The evidence is decided; ask about the customer's signature before anything closes.
    ///
    /// The summary is taken here, once, and carried through both screens: the sheet shows exactly
    /// the lines the digest will be taken over, so what the customer read and what the record
    /// proves they read cannot drift apart. A job that can produce no record has nothing to put in
    /// front of anybody, and closes the way it always did.
    private func beginSignOff(evidence: EvidenceSelection?) {
        guard let lines = model.customerSummaryLines, let heading = model.signOffHeading else {
            closeJob(evidence: evidence)
            return
        }
        let step = SignOffStep(lines: lines, jobNumber: heading.jobNumber,
                               dateLine: heading.dateLine, evidence: evidence)
        if reviewingEvidence != nil {
            pendingSignOff = step
            endReview()
        } else {
            signOffStep = step
        }
    }

    private func closeJob(evidence: EvidenceSelection? = nil) {
        do {
            let closed = try model.closeJob(evidence: evidence)
            signOffStep = nil
            endReview()
            typedReference = ""
            // Straight to the finished job: its record, its conversation, and Send report. The
            // close, the export and the delivery are the shipped ones — nothing here re-implements
            // any of them. It replaces the open job's page, so Back is the list (Plan HC).
            path = [.pastJob(sessionId: closed.session.id)]
        } catch {
            problem = error.localizedDescription
        }
    }

    private func openConversation() {
        switch model.openConversation() {
        case .none:
            problem = String(localized: "Nothing has been said on this job yet, so it has no conversation to open.")
        case .asks(let question):
            leaveThread = question
        case .open(let threadId):
            // Through the flow above, which has already resumed the thread — id *and* history.
            // All that is left is to put the technician in front of it.
            appState.openChatThread(threadId)
        }
    }

    /// Every job started on `day`, as one transcript file in the share sheet.
    private func exportDay(_ day: Date) {
        Task {
            if let trouble = await appState.presentTranscriptExport(.day(day)) {
                problem = trouble
            }
        }
    }

    private func readBackTheJob() {
        readBack = model.readBackLines
        if let speech = model.readBackSpeech {
            Task { await appState.speechService.speak(speech, source: .readAloud) }
        }
    }
}

/// One shared minute tick for the Job tab's elapsed line.
///
/// A published change per second would redraw the screen sixty times a minute for a value that
/// only changes once, and would keep re-announcing itself under a VoiceOver cursor. Minute
/// granularity matches what the record prints.
enum JobClock {
    static let tick = Timer.publish(every: 60, tolerance: 5, on: .main, in: .common).autoconnect()
}

/// The record on screen as well as in the ear, so a technician confirms what they can see.
struct ReadBackSheet: View {
    let lines: [String]
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        Text(line).font(.callout)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding()
            }
            .navigationTitle("The job so far")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { onDone() }
                }
            }
        }
    }
}

/// The customer sign-off step, while it is waiting on an answer (Plan FO P2c).
///
/// It holds the evidence decision the close is carrying, so that answering the sign-off is what
/// finally writes anything: a technician who backs out of this step has changed nothing at all.
struct SignOffStep: Identifiable, Equatable {
    /// The customer summary, taken once when the step opened. Both screens and the digest use
    /// exactly this, so what was read and what was recorded cannot differ.
    let lines: [String]
    let jobNumber: String
    let dateLine: String
    let evidence: EvidenceSelection?

    var id: String { jobNumber + dateLine }
}
