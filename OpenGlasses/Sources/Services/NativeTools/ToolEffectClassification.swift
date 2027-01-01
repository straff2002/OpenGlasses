import Foundation

// MARK: - Execution semantics for every registered tool
//
// One file rather than a line in each of a hundred tool types, because the security property here
// belongs to the *set*: what matters is that no acting tool is missing, that nothing has quietly
// drifted to a weaker class, and that the whole list can be read in one sitting during review.
// `ToolEffectClassificationTests` enumerates the live registry against this, so a tool added without
// a row fails the build rather than silently inheriting `conservativeDefault`.
//
// How to read a row:
//   .read       — leaves nothing behind; a timeout is an authoritative "it didn't happen"
//   .local      — writes on-device or user-store state
//   .external   — sends data off the device or changes a third-party service
//   .actuation  — changes physical device or real-world state
// The cancellation argument says whether asking the running work to stop is worth anything, and
// the idempotency argument whether repeating the identical call duplicates its effect. Both are
// judged from what `execute(args:)` actually does, not from what the tool is called.
//
// Where a tool has several actions, the row is the *strongest* one: a tool that can both read and
// write is classified by the write, because the classification is consulted before the arguments
// are known to be safe.

// MARK: Reads

extension WeatherTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension DateTimeTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension CalculatorTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension UnitConversionTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension SizeCheckTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension CurrencyTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension NewsTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension WebSearchTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension WordDefinitionTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension TranslationTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension TranslateSignMenuTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension AskLocalPhraseTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension WhereAmITool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension LocationSearchTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension TravelTimeTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension EmergencyInfoTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension AircraftOverheadTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension VehicleTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension DeviceInfoTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension PedometerTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
// Reads Health (up to 30 small statistics queries for "usual by now") and may speak the answer
// itself before returning, so it gets a longer budget than the router default.
extension HealthSummaryTool {
    var executionSemantics: ToolExecutionSemantics { .read(.bestEffort, timeout: .seconds(45)) }
}
extension ContactsTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension ListNotesTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension ListSavedLocationsTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension SessionSearchTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension SpokenNotificationTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension MemorySearchTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension ConversationSummaryTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension HealthSafetyTool { var executionSemantics: ToolExecutionSemantics { .read() } }
extension NetworkCalcTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension DomainCalcTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
/// Reads one cell of a table the phone extracted from the vault's own manuals (Plan JJ P1). It
/// notes what it cited so "show me the table" can open it — in-memory session state, as a manual
/// lookup's passages are — and writes, opens and sends nothing.
extension TableLookupTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
/// Reads the office history the open job (or the next job ahead) carried; writes and sends nothing.
extension ServiceHistoryTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension FoodAnalysisTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension ShazamTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension DiscoverCapabilitiesTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
/// Reads the app's own tool definitions (Plan IU); touches nothing.
extension ToolLookupTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension ProcessingSummaryTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension AppHelpTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension YieldToHumanTool { var executionSemantics: ToolExecutionSemantics { .read() } }
/// Reads an already-published frame rather than triggering the shutter, so no hardware moves.
extension BarcodeScannerTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension ColorIdentifierTool { var executionSemantics: ToolExecutionSemantics { .read(.notCancellable) } }
extension QRContextTool { var executionSemantics: ToolExecutionSemantics { .read() } }
/// A model round trip over the current frame; slower than a local read, still a read.
extension VisionAssessTool {
    var executionSemantics: ToolExecutionSemantics { .read(timeout: .seconds(60)) }
}
/// A still, a model read of the pack when there is no barcode, then one web search (Plan IZ P1).
/// Nothing is written: a price watch is `price_watch`'s.
extension ProductLookupTool {
    var executionSemantics: ToolExecutionSemantics { .read(timeout: .seconds(60)) }
}
/// 'set' makes one web search and files a watch on the phone; 'stop' changes the list (Plan IZ P2).
extension PriceWatchTool {
    var executionSemantics: ToolExecutionSemantics { .local(timeout: .seconds(60)) }
}
/// Reads EventKit and weather through the shared deterministic My Day service.
extension DailyBriefingTool {
    var executionSemantics: ToolExecutionSemantics { .read(timeout: .seconds(45)) }
}

// MARK: Local mutations

extension SaveNoteTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension NotesVaultTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension HealthVaultTool { var executionSemantics: ToolExecutionSemantics { .local() } }
/// A delete waits for the wearer to answer, hence the longer time.
extension ContextualNoteTool { var executionSemantics: ToolExecutionSemantics { .local(timeout: .seconds(60)) } }
extension ProjectNoteTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension PlaybookTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension MeetingSummaryTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension SocialContextTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension BrainTool { var executionSemantics: ToolExecutionSemantics { .local() } }
/// Reads memory, and forgets or corrects one fact on the wearer's say-so — on-device stores only;
/// a gateway copy is queued for deletion, never sent anything new.
extension MyMemoryTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension AgentDiaryTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension AgentDocumentTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension AgentScheduleTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension DocumentRAGTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension SaveLocationTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension GeofenceTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension CarReminderTool { var executionSemantics: ToolExecutionSemantics { .local() } }
/// Adding the first one can put iOS's own question about notifications in front of the wearer.
extension KeepAskingTool { var executionSemantics: ToolExecutionSemantics { .local(timeout: .seconds(60)) } }
/// Files a watcher on the phone. The first one can put iOS's questions in front of the wearer (Plan JO).
extension WatchTool { var executionSemantics: ToolExecutionSemantics { .local(timeout: .seconds(60)) } }
/// Setting a pattern reads it back and waits for a yes (`ShiftsTool.answerWithin`).
extension ShiftsTool { var executionSemantics: ToolExecutionSemantics { .local(timeout: .seconds(ShiftsTool.answerWithin + 10)) } }
extension TourTool { var executionSemantics: ToolExecutionSemantics { .local() } }
/// Changing an event with guests, or deleting one, waits for the wearer to answer, hence the longer time.
extension CalendarTool { var executionSemantics: ToolExecutionSemantics { .local(timeout: .seconds(60)) } }
extension AppleRemindersTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension AlarmTool { var executionSemantics: ToolExecutionSemantics { .local(.bestEffort) } }
extension FitnessCoachingTool { var executionSemantics: ToolExecutionSemantics { .local() } }
// A measurement writes its reading to Apple Health (the wearer's own store) and `find` lights the
// ring; an oxygen run takes about 45 s, so the tool answers inside its own 60 s (Plan MZ §6).
extension RingTool {
    var executionSemantics: ToolExecutionSemantics { .local(.bestEffort, timeout: .seconds(60)) }
}
extension GolfModeTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension CaptureFlowTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension ProcedureRunnerTool { var executionSemantics: ToolExecutionSemantics { .local() } }
/// Reads the vault's chains and tables; `start`, `answer` and `stop` move the job's running chain,
/// and a finished or stopped chain files its read-back on the job as a reading (Plan JJ P2).
/// `list` and `status` only read, but the row is the strongest action's.
extension RuleChainTool { var executionSemantics: ToolExecutionSemantics { .local() } }
/// Checks a proposed chain against the job's retrieved passages and holds it for the technician's
/// go; nothing runs and nothing is filed (Plan JJ P3).
extension ProposeChainTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension BadgeScanTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension LiveCoachTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
extension TimerTool {
    var executionSemantics: ToolExecutionSemantics { .local(.cooperative, idempotency: .intrinsic) }
}
extension PomodoroTool {
    var executionSemantics: ToolExecutionSemantics { .local(.bestEffort, idempotency: .intrinsic) }
}
extension ClipboardTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
extension ObjectMemoryTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
// May send a filtered image to the selected vision model, then save the extracted memory.
extension RememberSceneTool {
    var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, timeout: .seconds(60)) }
}
extension VoiceSkillsTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
extension PinFrameTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
// Reads the manuals and puts a page on the phone. Nothing leaves the device and staging the same
// figure twice leaves the same figure staged, so a redelivered call costs a redundant sheet at
// worst.
extension ManualFigureTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
// Opens the page the last answer cited, on the phone. Nothing leaves the device; a redelivered
// call presents the same pages again, and the notification for a locked phone has one identifier,
// so a second one replaces the first rather than stacking.
extension ShowSourceTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
// Opens a request for the technician to scan, or forgets a saved capture. The tool itself does
// not trigger a shutter or send anything; a timeout cannot undo a request already presented.
extension ManualCaptureTool {
    var executionSemantics: ToolExecutionSemantics { .local() }
}
extension NewTopicTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
// Starts, pauses or stops the wearer's own reminder session and writes the chosen side to local
// settings. Nothing leaves the device, and every action converges: starting a running session,
// stopping a stopped one, or setting the side twice all land on the same state.
extension ScanAssistTool {
    var executionSemantics: ToolExecutionSemantics { .local(idempotency: .intrinsic) }
}
// The work-record tools (Plan EM). All three write session state and the append-only audit log and
// nothing else — the queued operations they leave behind are local tombstones until an endpoint is
// configured, so nothing has left the device when one of these returns. None is idempotent: a
// redelivered call is a second recommendation, a second decision, or a second order.
extension ProposeTaskTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension TaskTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension PartsRequestTool { var executionSemantics: ToolExecutionSemantics { .local() } }
// van_stock writes the phone's own log of what is on the van and nothing else (Plan IH P1). Its
// strongest action is a write; a repeated identical write inside a few seconds is recorded once.
extension VanStockTool { var executionSemantics: ToolExecutionSemantics { .local() } }
// supplier_stock reads a supplier's sheet (Plan NS) and keeps the copy it read, the way a cache is
// kept; it writes nothing of the wearer's and sends nothing the model wrote. A question waits at most
// three seconds for the read, so the router's default budget is ample.
extension SupplierStockTool { var executionSemantics: ToolExecutionSemantics { .read() } }
// goals writes the wearer's own goal list on the phone (Plan IW P1). Its strongest action is a
// write; 'add' with no steps waits on one structured model call, so it gets that call's budget.
extension GoalsTool { var executionSemantics: ToolExecutionSemantics { .local(timeout: .seconds(60)) } }
// activity reads the trail, the goals and the scheduled tasks, and changes nothing.
extension ActivityTool { var executionSemantics: ToolExecutionSemantics { .read() } }
// Files, amends or withdraws a candidate in the phone's own store; nothing leaves the device in P1.
extension TeamLearningTool { var executionSemantics: ToolExecutionSemantics { .local() } }
// Readings and evidence choices are written onto the open job and nowhere else (Plan GB P3).
extension ReadingTool { var executionSemantics: ToolExecutionSemantics { .local() } }
extension EvidenceTool { var executionSemantics: ToolExecutionSemantics { .local() } }
// deliver_report only *stages* a report: the composer is what sends it, and only a person can tap
// Send. So the tool itself is local — nothing has left the device when it returns — and it is not
// idempotent, because a redelivered call is a second composer over the first.
extension DeliverReportTool { var executionSemantics: ToolExecutionSemantics { .local() } }
// record_clip writes a video file under the session and a row in its catalogue (Plan FO P2b).
// Local: nothing leaves the device — a clip only travels if the technician chooses it at close and
// then taps Send. Not idempotent: a redelivered "start" is a second clip on the job, and a
// redelivered "stop" would end one the technician had just begun. Cooperative cancellation,
// because a running clip can be stopped cleanly at any moment and what was captured is kept.
extension RecordClipTool {
    var executionSemantics: ToolExecutionSemantics { .local(.cooperative) }
}
// instant_replay copies part of the on-phone replay buffer into Recordings, the open job or (when
// asked) Photos. Local: nothing leaves the device. Not idempotent — a redelivered save is a second
// file — and not cancellable once the passthrough export has begun.
extension InstantReplayTool {
    var executionSemantics: ToolExecutionSemantics { .local(.notCancellable) }
}
// memory_rewind's strongest action, `start`, begins keeping the last minutes of what the microphone
// hears, in memory on the phone; `stop` clears it. `rewind` and `status` only read. Starting a
// running buffer or stopping a stopped one lands on the same state, so a repeat is harmless. The
// wearer confirms every `start` (`ToolAuthorizationPolicy.personConfirmedSummary`).
extension MemoryRewindTool {
    var executionSemantics: ToolExecutionSemantics { .local(.notCancellable, idempotency: .intrinsic) }
}

// MARK: External mutations

extension SendMessageTool { var executionSemantics: ToolExecutionSemantics { .external(.bestEffort) } }
extension MultiChannelMessageTool { var executionSemantics: ToolExecutionSemantics { .external(.bestEffort) } }
extension SendPictureTool { var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, timeout: .seconds(75)) } }
extension PhoneCallTool { var executionSemantics: ToolExecutionSemantics { .external(.bestEffort) } }
// Waits up to `ShortcutRunner.longestRun` for the Shortcut's reply, so its own budget is a
// little longer: the runner's honest "sent nothing back" then wins over the router's timeout.
extension SiriShortcutsTool {
    var executionSemantics: ToolExecutionSemantics {
        .external(.bestEffort, timeout: .seconds(ShortcutRunner.longestRun + 5))
    }
}
extension EscalateToExpertTool { var executionSemantics: ToolExecutionSemantics { .external(.bestEffort) } }
extension FieldSessionTool { var executionSemantics: ToolExecutionSemantics { .external(.bestEffort) } }
extension FirstAidTool { var executionSemantics: ToolExecutionSemantics { .external(.bestEffort) } }
/// Uploads clinical data. A server-side idempotency key would make a repeat safe; there is no wire
/// support for one today, so a repeat is a second export.
extension MedicalExportTool {
    var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, timeout: .seconds(90)) }
}
/// Dispatches an arbitrary task to a remote coding agent — the same blast radius as the gateway.
extension AgentControlTool {
    var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, timeout: .seconds(60)) }
}
extension OpenClawSkillsTool {
    var executionSemantics: ToolExecutionSemantics {
        .external(.cooperative, idempotency: .intrinsic, timeout: .seconds(60))
    }
}
/// Hands the user off to another app with a payload. Launching twice lands in one place.
extension OpenAppTool {
    var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, idempotency: .intrinsic) }
}
/// Looks a show up, then hands the wearer to the Podcasts app; opening twice lands in one place.
extension PodcastTool {
    var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, idempotency: .intrinsic) }
}
extension DirectionsTool {
    var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, idempotency: .intrinsic) }
}
extension ChineseAppsTool {
    var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, idempotency: .intrinsic) }
}
extension AsianMessagingTool {
    var executionSemantics: ToolExecutionSemantics { .external(.bestEffort, idempotency: .intrinsic) }
}

// MARK: Physical actuation

// The first request waits for iOS's Home data question (`HomeDataAsk.answerLimit`), then for the homes.
extension HomeKitTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic, timeout: .seconds(45)) }
}
extension HomeAssistantTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(.cooperative) }
}
extension QuickActionTool { var executionSemantics: ToolExecutionSemantics { .actuation(.bestEffort) } }
extension FlashlightTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension BrightnessTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
// Play-by-name may ask for Apple Music access (a system prompt the wearer answers) and then search
// the catalogue, and a speaker command waits on Home Assistant, so it gets more than the default.
extension MusicControlTool { var executionSemantics: ToolExecutionSemantics { .actuation(timeout: .seconds(45)) } }
extension AudioRecordingTool { var executionSemantics: ToolExecutionSemantics { .actuation() } }
extension PhotoLogTool { var executionSemantics: ToolExecutionSemantics { .actuation() } }
// Takes a photo, files it on the job and records the readings, after a model round trip on the
// still — so the photo_log row, with structured vision's longer budget.
extension RefrigerantGaugeTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(timeout: .seconds(60)) }
}
extension SafetyAssessmentTool { var executionSemantics: ToolExecutionSemantics { .actuation() } }
extension StudyTool { var executionSemantics: ToolExecutionSemantics { .actuation() } }
extension TeleprompterTool { var executionSemantics: ToolExecutionSemantics { .actuation() } }
extension VideoRecordingTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension LiveTranslationTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
// Only asks: the start comes after the reply, and asking twice starts one conversation.
extension LiveConversationTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension NavigationAssistTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension NavigateTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(.bestEffort, idempotency: .intrinsic) }
}
// Saves or forgets one spot on the phone, but its strongest actions start walking guidance and
// take a photo through the glasses. Saving the same spot twice leaves one active spot.
extension ParkingTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(.bestEffort, idempotency: .intrinsic) }
}
extension ReadingSessionTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(.bestEffort, idempotency: .intrinsic) }
}
// The shutter tools: each triggers a real capture on the glasses, then reads the result. Repeating
// one costs another frame but converges on the same answer.
extension CapturePhotoTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension DocumentScanTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension SmartCaptureTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension ReadingAccessibilityTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension MedicationIdentifierTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension MoneyIdentifierTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
// The lookup itself is a read and the camera path captures a photo; `set_equipment` /
// `clear_equipment` also write the session's active equipment and its audit log. The row is the
// strongest of those, which the camera already made `.actuation`, so recording the machine changes
// nothing here — noted because the tool's semantics widened (Plan EL).
extension EquipmentLookupTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
// Same shape as equipment lookup: the manual search itself is a read, but the camera path
// captures a photo when no query is given.
extension ManualLookupTool {
    var executionSemantics: ToolExecutionSemantics { .actuation(idempotency: .intrinsic) }
}
extension LookCloselyTool {
    var executionSemantics: ToolExecutionSemantics {
        .actuation(.bestEffort, idempotency: .intrinsic, timeout: .seconds(45))
    }
}

// MARK: Deliberately unclassified

/// A user-authored HTTP call. Its target, method, and body are configuration, so there is nothing
/// here to inspect and no honest classification but the worst case. This is the intended answer for
/// this type, not outstanding debt — the migration test lists it as such.
///
/// One that runs a Shortcut waits as `run_shortcut` does; everything else about it is the worst case too.
extension CustomToolWrapper {
    var executionSemantics: ToolExecutionSemantics {
        let worst = ToolExecutionSemantics.conservativeDefault
        guard definition.actionType == .shortcut else { return worst }
        return ToolExecutionSemantics(effect: worst.effect, cancellation: worst.cancellation,
                                      idempotency: worst.idempotency, timeout: .seconds(ShortcutRunner.longestRun + 5))
    }
}
