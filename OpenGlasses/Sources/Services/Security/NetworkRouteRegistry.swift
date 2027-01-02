import Foundation

/// What a route can carry off the device. Coarse on purpose: the point is to make the privacy
/// manifest and the medical local-only rule checkable, not to describe payload shapes.
enum NetworkDataClass: String, CaseIterable, Sendable {
    /// Microphone or glasses audio, raw or encoded.
    case audio
    /// Speech-to-text output, conversation turns, notes — anything the wearer or a bystander said.
    case transcript
    /// Camera frames or stills.
    case frame
    /// Anything that could be protected health information: clinical notes, vitals, FHIR resources.
    case healthFact
    /// API keys, bearer tokens, OAuth codes.
    case credential
    /// Coarse or precise device location.
    case location
    /// Prompt text assembled by the app, including tool arguments the model produced.
    case promptText
    /// Names, phone numbers, addresses drawn from the address book.
    case contactData
    /// Model or asset bytes flowing *inbound*; the outbound half is an identifier only.
    case modelAsset
    /// Carries no user-derived content at all — a fixed catalog or health-check request.
    case telemetryFree
    /// An identifier for this phone the app made itself: the seat key's public half and the
    /// enrolment id a seat-checked licence's check-in sends (Plan JS P2). Never a vendor id.
    case deviceIdentifier
    /// A clinic's own stock rows (Plan NK): a day, a line, a lot, a kind of movement, a quantity, a
    /// waste reason and a row key — `ClinicalStockShareRow`, never a person.
    case inventoryRows
    /// Proof of a subscription (Plan OB P2): the store's signed transaction, or a team's licence code.
    case subscriptionProof
    /// Plan QB: who a person is at work, inside the Microsoft token that proves it: a name, a work
    /// address, and Microsoft's ids for them and their company's directory.
    case workName
    case workEmail
    case workAccountID
}

extension NetworkDataClass {
    /// The `NSPrivacyCollectedDataType` this class has to appear as in `PrivacyInfo.xcprivacy`,
    /// or nil when it needs no declaration. `PrivacyManifestReconciliationTests` walks the registry
    /// against the manifest so a new route cannot start sending a category the manifest denies.
    var privacyManifestType: String? {
        switch self {
        case .audio: return "NSPrivacyCollectedDataTypeAudioData"
        case .transcript, .promptText: return "NSPrivacyCollectedDataTypeOtherUserContent"
        case .frame: return "NSPrivacyCollectedDataTypePhotosorVideos"
        case .healthFact: return "NSPrivacyCollectedDataTypeHealth"
        case .location: return "NSPrivacyCollectedDataTypePreciseLocation"
        case .contactData: return "NSPrivacyCollectedDataTypeContacts"
        case .credential:
            // The user's own key, sent to the vendor it belongs to so that vendor can serve them.
            // Apple's categories describe data the developer collects about the user; this is
            // neither collected by us nor about them.
            return nil
        case .modelAsset:
            // The outbound half is an identifier; the bytes travel inbound.
            return nil
        case .telemetryFree:
            return nil
        case .deviceIdentifier:
            return "NSPrivacyCollectedDataTypeDeviceID"
        case .subscriptionProof:
            // `agentRelay` is the only route that sends it, to our own relay
            // (`Config.agentRelayDefaultHost`).
            return "NSPrivacyCollectedDataTypePurchaseHistory"
        case .workName: return "NSPrivacyCollectedDataTypeName"
        case .workEmail: return "NSPrivacyCollectedDataTypeEmailAddress"
        case .workAccountID: return "NSPrivacyCollectedDataTypeUserID"
        case .inventoryRows:
            // The clinic's vials, written to the clinic's own Microsoft 365 with the clinic user's
            // own sign-in. Nothing about the user, and nothing the developer or a partner of ours
            // receives: the destination is the clinic's record, as a FHIR export's is.
            return nil
        }
    }
}

/// Where a route's endpoint lives. Drives which addresses `EndpointPolicy` will accept.
enum NetworkEndpointClass: String, CaseIterable, Sendable {
    /// A cloud service whose host the user configured (their API key, their account).
    case userConfiguredCloud
    /// A cloud service this app talks to by default at a host we ship.
    case firstPartyCloud
    /// A server on the wearer's own LAN — Home Assistant, an MCP server, a local LLM host.
    case localNetwork
    /// 127.0.0.1 / ::1 only.
    case loopback
    /// The open web, reached with a URL the model or the user supplied.
    case publicWeb
    /// An OpenClaw-style agent gateway.
    case gateway

    /// Which classes may address loopback or RFC1918 space.
    ///
    /// `gateway` is here because an agent gateway has a first-class LAN mode — the gateway config
    /// carries a `lanURL` alongside its tunnel URL, and a self-hosted gateway on the wearer's own
    /// machine is the ordinary case, not a workaround. Everything else must reach a public host.
    var permitsPrivateNetwork: Bool {
        switch self {
        case .localNetwork, .loopback, .gateway: return true
        case .userConfiguredCloud, .firstPartyCloud, .publicWeb: return false
        }
    }

    /// Cleartext `http` is tolerated where the destination is provably on the wearer's own
    /// network. The one other case is `permitsCleartextToTailnetName`; everywhere else it is a
    /// Release-build rejection.
    var permitsCleartextHTTP: Bool { permitsPrivateNetwork }

    /// On which classes the app's own rule does not refuse cleartext to a Tailscale name
    /// (`EndpointPolicy.isTailnetName`). Whether iOS allows the request is a separate question.
    ///
    /// The name cannot be proved private, so this is narrower than `permitsCleartextHTTP`: only
    /// the classes that call the wearer's own servers. `loopback` is left out because such a route
    /// talks to this phone and has no business with a name on another machine.
    var permitsCleartextToTailnetName: Bool {
        switch self {
        case .localNetwork, .gateway: return true
        case .loopback, .userConfiguredCloud, .firstPartyCloud, .publicWeb: return false
        }
    }
}

/// What Medical Compliance's "local only" promise means for a given route.
enum MedicalRoutePolicy: Equatable, Sendable {
    /// Refuse the request outright while medical local-only is on.
    case blockedWhenLocalOnly
    /// Permitted even in local-only mode, with the reason it does not break the promise.
    case allowedLocalOnly(String)
    /// The promise does not govern this route, with the reason.
    case notApplicable(String)

    var blocksLocalOnly: Bool { self == .blockedWhenLocalOnly }

    /// The one-line justification an audit reads. Blocked routes need none.
    var justification: String? {
        switch self {
        case .blockedWhenLocalOnly: return nil
        case .allowedLocalOnly(let why), .notApplicable(let why): return why
        }
    }
}

/// Every outbound network route the app can originate, named once so the medical local-only rule,
/// the endpoint rules and the privacy manifest can all be checked against the same list.
///
/// `NetworkRouteRegistryTests` scrapes the source tree for `URLSession`/`webSocketTask`/`NWConnection`
/// owners and fails when an owning type maps to no case here, so a new network client cannot be
/// added without declaring what it sends and where.
enum NetworkRoute: String, CaseIterable, Sendable {

    // MARK: Speech to text
    case deepgramLiveTranscription
    case deepgramBatchTranscription
    /// Plan JM P2 — dictation through a cloud recogniser the wearer chose. Separate from the
    /// diarization routes: a different switch, a different purpose.
    case deepgramDictation
    case openAIDictation
    case elevenLabsDictation

    // MARK: Text to speech
    case elevenLabsSpeechSynthesis
    case elevenLabsVoiceCatalog
    /// Plan ID item 5: the OpenAI and xAI voices. OpenAI publishes no voice list, so no catalog.
    case openAISpeechSynthesis
    case xaiSpeechSynthesis
    case xaiVoiceCatalog
    /// Plan JZ: the Gemini voice, with the saved Gemini model's key. Its voices are a fixed list;
    /// its speech models come from the key's own model list.
    case geminiSpeechSynthesis
    case geminiSpeechModelCatalog
    /// Plan PN: the Murf and Inworld voices, each with a key of its own.
    case murfSpeechSynthesis
    case murfVoiceCatalog
    case inworldSpeechSynthesis
    case inworldVoiceCatalog

    // MARK: Realtime and translation
    case openAIRealtimeSession
    /// Plan OQ: a GPT-Live session, created over HTTPS and then carried by WebRTC.
    case openAILiveSession
    case openAICompatibleRealtimeSession
    case geminiLiveSession
    case geminiLiveModelCatalog
    case cloudTranslationCaptions

    // MARK: Model reasoning
    case llmCompletion
    case intentClassification
    case providerModelCatalog
    case conversationRecallSummary
    /// Plan GE: the one check that decides an offline conversation can move back to the cloud.
    case connectivityProbe

    // MARK: Tools
    case webSearch
    // Weather itself is WeatherKit's own request (no transport of ours, so no route — the same
    // rule as MusicKit and MapKit search); only the attribution-mark download is ours.
    case weatherAttributionMark
    case newsHeadlines
    /// Apple's public podcast directory: a show looked up by the words the wearer said (Plan JF).
    case podcastDirectory
    case currencyRates
    case aircraftOverhead
    case aedDirectory
    case homeAssistantCommand
    case homeAssistantEntityCache
    case openClawSkillCatalog

    // MARK: Gateways and bridges
    case openClawGatewaySocket
    case openClawBridgeRequest
    case openClawEventStream
    case gatewayConnectionTest
    case hermesBridgeSession
    /// Plan JP: Hermes Agent's own OpenAI-compatible API server — a conversation turn over HTTP,
    /// beside the bridge script's socket above.
    case hermesAgentAPI
    case mcpHTTPTransport
    /// Plan OY P2: the documents that say where an MCP server wants its callers to sign in, and the
    /// token requests that follow.
    case mcpSignIn
    case customAgentHarness
    case expertBridgeWebhook
    case expertSignaling
    case offlineEndpointSync
    case workizAPI
    /// Plan MM P2: the business's own Square account as its stock system. One route per stock
    /// system; every one rides the common stock transport (`URLSessionStockSystemTransport`).
    case squareStockAPI
    /// Plan NS: a supplier's stock sheet, read by the link the company was given (the tab's CSV
    /// export, with one redirect allowed to Google's content host).
    case supplierSheetLink
    /// Plan NS: a supplier's stock sheet, read through the Sheets API with an hour-long read-only
    /// token. Rides the same transport as `supplierSheetLink` (`URLSessionSupplierSheetTransport`).
    case supplierSheetAPI
    case webRTCBrowserStreaming
    case twitchChatSocket
    /// A recorded job's bundle sent to the organisation's office over the managed connection
    /// (Plan HE). Not a `URLSession`: the bytes are carried by the embedded office engine.
    case jobRecordingOfficeSync

    // MARK: Catalogs
    case clawHubCatalog
    case vaultPackCatalog
    case playbookHTTPStep
    /// An installed recipe add-on's `http` step (Plan GF): a public HTTPS host the add-on names in
    /// its permissions, called with what the model filled into the add-on's parameters.
    case recipeAddOn
    /// A documentation page the assistant reads while building an add-on the wearer asked for:
    /// a public HTTPS address the authoring model chose from a web search.
    case addOnAuthoringDocs
    case localizationCatalogDownload

    // MARK: On-device model acquisition
    case localModelRepositoryMetadata
    case localModelDownload
    case ttsVoiceModelDownload
    case asrModelDownload
    case fingerspellingModelDownload
    case searchModelDownload

    // MARK: Medical records
    case fhirExport
    case fhirConnectionTest
    /// Plan NK: a clinic's stock rows (inventory only) appended to, and read back from, a workbook
    /// in the clinic's own Microsoft 365, with the clinic user's own sign-in. The token requests to
    /// the sign-in host ride the same transport.
    case clinicStockRecord

    // MARK: Licensing
    /// Plan JS P2: a seat-checked organisation licence claims, renews and releases this phone's
    /// seat with the vendor's licence service.
    case licenceSeatLease
    /// Plan QB: the person's sign-in with Microsoft, for a company that uses it. The code for a token,
    /// and the token's renewals. The token itself goes to the licence service on `licenceSeatLease`.
    case companySignInToken
    /// Plan NG: a team learning a technician filed, sent to the company's administrator in the
    /// portal over the seat channel, and the administrator's decisions fetched back. Rides the seat
    /// client's transport (`licenceSeatLease`) under its own medical guard call.
    case teamLearningPortal
    /// Plan NS: an hour-long read-only token for a supplier's sheet, asked of the licence service over
    /// the seat channel. Rides the seat client's transport (`licenceSeatLease`) under its own guard.
    case supplierSheetToken
    /// Plan NS P5: a supplier's signed in-store card, read from the licence host by the card's id when
    /// a person scans the supplier's code or opens its link, and about once a day after.
    case supplierCard

    // MARK: Agent addresses
    /// Plan OB P2: the wearer's agent mailboxes on the relay. Makes one, checks in (which brings back
    /// sealed messages), leaves a sealed picture and deletes one. Opened only while "Connect your own agents" is on.
    case agentRelay
    /// Plan IC: a picture straight to a paired computer of the wearer's, over their own network.
    case pairedComputer
    /// Plan IC P8: an address at Avenkin's push service for each paired computer, so that the computer can have
    /// this phone show a notification.
    case computerPush

    // MARK: Account linking
    case chatGPTOAuthToken
    case googleOAuthToken
    case xaiOAuthToken

    // MARK: Local listeners
    case mcpGlassesListener
    case loopbackOAuthCallback
    /// Development-only (`DAT_MOCK_DISPLAY`, Debug Simulator builds): the simulated Display's test server.
    case simulatedDisplayTestServer
}

extension NetworkRoute {

    /// One sentence, in the terms a privacy reviewer uses.
    var purpose: String {
        switch self {
        case .deepgramLiveTranscription: return "Stream captured audio to the diarization vendor for live who-said-what transcription."
        case .deepgramBatchTranscription: return "Upload a recorded audio file for diarized transcription after the fact."
        case .deepgramDictation: return "Stream the audio of a question the wearer is asking to Deepgram, with the wearer's own key, when they chose it as the recognizer."
        case .openAIDictation: return "Upload the audio of a question the wearer just asked to OpenAI's transcription endpoint, with the OpenAI API key, when they chose it as the recognizer."
        case .elevenLabsDictation: return "Upload the audio of a question the wearer just asked to ElevenLabs' transcription endpoint, with the ElevenLabs API key, when they chose it as the recognizer."
        case .elevenLabsSpeechSynthesis: return "Send the assistant's reply text to the cloud voice vendor and play back the returned audio."
        case .elevenLabsVoiceCatalog: return "List the voices the configured key may use, for the voice picker."
        case .openAISpeechSynthesis: return "Send the assistant's reply text to OpenAI's speech endpoint with the OpenAI key and play back the returned audio."
        case .xaiSpeechSynthesis: return "Send the assistant's reply text to xAI's speech endpoint with the xAI key or sign-in and play back the returned audio."
        case .xaiVoiceCatalog: return "List the voices the xAI key or sign-in may use, for the voice picker."
        case .geminiSpeechSynthesis: return "Send the assistant's reply text to Google's Gemini speech model with the Gemini key and play back the returned audio."
        case .geminiSpeechModelCatalog: return "List the models the Gemini key may use, to offer its speech models in the voice picker."
        case .murfSpeechSynthesis: return "Send the assistant's reply text to Murf's speech endpoint with the Murf key and play back the returned audio."
        case .murfVoiceCatalog: return "List the voices the Murf key may use, for the voice picker."
        case .inworldSpeechSynthesis: return "Send the assistant's reply text to Inworld's speech endpoint with the Inworld key and play back the returned audio."
        case .inworldVoiceCatalog: return "List the voices the Inworld key may use, for the voice picker."
        case .openAIRealtimeSession: return "Hold a live speech-to-speech session, streaming audio and optional frames both ways."
        case .openAILiveSession: return "Create a GPT-Live session with the wearer's OpenAI key, then stream audio and optional camera video both ways."
        case .openAICompatibleRealtimeSession: return "Hold a live session with the OpenAI-compatible server explicitly configured by the wearer."
        case .geminiLiveSession: return "Hold a live multimodal session, streaming audio and optional frames both ways."
        case .geminiLiveModelCatalog: return "List the realtime models the configured key may use."
        case .cloudTranslationCaptions: return "Translate captured speech in the cloud for translated captions."
        case .llmCompletion: return "Send the assembled prompt, history and any attached frames to the selected model provider."
        case .intentClassification: return "Classify an utterance into an intent using the configured model provider."
        case .providerModelCatalog: return "List the models a configured provider key may use."
        case .conversationRecallSummary: return "Summarize retrieved past conversation turns and recording excerpts into a cited answer."
        case .connectivityProbe: return "Send a content-free HEAD request to the configured model provider's own host to confirm the connection is back before an offline conversation returns to the cloud."
        case .webSearch: return "Run a web search for a query the wearer or the model produced."
        case .weatherAttributionMark: return "Download the Apple Weather mark shown beside weather data, as Apple requires; the request names a fixed image and nothing about the wearer."
        case .newsHeadlines: return "Fetch news headlines for a topic."
        case .podcastDirectory: return "Look a podcast up by name in Apple's public directory so its episode can open in the Podcasts app; only the words the wearer said are sent."
        case .currencyRates: return "Fetch published exchange rates."
        case .aircraftOverhead: return "Fetch aircraft positions near the device's coarse location."
        case .aedDirectory: return "Look up publicly listed defibrillator locations near the device."
        case .homeAssistantCommand: return "Call the wearer's Home Assistant instance to read or change device state."
        case .homeAssistantEntityCache: return "Refresh the cached list of the wearer's Home Assistant entities."
        case .openClawSkillCatalog: return "List or search the skills the configured agent gateway offers."
        case .openClawGatewaySocket: return "Hold the agent gateway's duplex session, carrying prompts, transcripts and frames."
        case .openClawBridgeRequest: return "Send a single request to the agent gateway and read its reply."
        case .openClawEventStream: return "Subscribe to the agent gateway's event stream."
        case .gatewayConnectionTest: return "Health-check a gateway URL and token the user just entered."
        case .hermesBridgeSession: return "Exchange session data with a Hermes bridge host on the wearer's network."
        case .hermesAgentAPI: return "Send a conversation turn — and, for a visual question, one privacy-filtered glasses still — to the Hermes Agent API server on the wearer's network, and check that it answers."
        case .mcpHTTPTransport: return "Call a configured MCP server's HTTP transport with a tool request."
        case .mcpSignIn: return "Sign in to an MCP server the wearer set up: read where it says to sign in, register the app there, exchange the code from the sign-in page for tokens, renew them and end them."
        case .customAgentHarness: return "Drive a user-supplied agent endpoint with the conversation so far."
        case .expertBridgeWebhook: return "Notify a Field Assist expert endpoint that help was requested."
        case .expertSignaling: return "Exchange WebRTC signaling so an expert can see the wearer's camera."
        case .webRTCBrowserStreaming: return "Relay camera frames to a browser viewer through the signaling server."
        case .teamLearningPortal: return "Send a team learning the technician filed, in a company whose vaults come from the licence portal, to the company's administrator through the vendor's licence service, signed by this phone's seat: the job number, a key for the job made from its id, the machine, the technician's name as their team sees it, what they found, the symptom and fix, and the pages and citations by name with photos and readings by count, never a photo, reading, customer or site; and fetch the administrator's decisions back."
        case .licenceSeatLease: return "Claim, renew or release this phone's seat on a seat-checked organisation licence with the vendor's licence service, about once a day: the enrolment id, a public key made for this phone, the app build and the profile id, and on a renewal the ids and versions of the organisation's own vaults installed here, and nothing else. When the person joined by signing in with their work account, each of these, and the request that joins the phone to the company, also carries the Microsoft token that names them: their name, work email address and Microsoft ids."
        case .companySignInToken: return "Exchange or renew the Microsoft sign-in of a person who joined their company with a work account, for a token that only the vendor's licence service accepts. It reads nothing from Microsoft."
        case .workizAPI: return "Read assigned jobs and write a confirmed work report to the technician’s Workiz account."
        case .squareStockAPI: return "Read stock, items and locations from the business's own Square account, and write the parts-used adjustments a person confirmed, with the key pasted on this phone."
        case .supplierSheetLink: return "Read a supplier's stock list, by part, branch and quantity, from the Google Sheet the supplier shares by link: the sheet's address is sent to Google and nothing else; no prompt text, person or job. Each branch address the company's profile gives is placed once with Apple's geocoder (only the address is sent), and the technician's location orders the answer on the phone and is never sent."
        case .supplierSheetAPI: return "Read a supplier's stock list, by part, branch and quantity, from the Google Sheet the supplier shares with its service account, through the Sheets API with a read-only token: the sheet's id and the token are sent to Google and nothing else; no prompt text, person or job. Each branch address the company's profile gives is placed once with Apple's geocoder (only the address is sent), and the technician's location orders the answer on the phone and is never sent."
        case .supplierSheetToken: return "Ask the vendor's licence service, signed by this phone's seat, for an hour-long read-only token for a supplier's stock sheet: the seat's lease and the supplier's id, and nothing else."
        case .supplierCard: return "Fetch a supplier's signed stock-list card from the vendor's licence service, by the card's id from the supplier's code the person scanned or the link they opened, when it is added and about once a day after: one GET with no cookie, account, seat or identifier of this phone, and nothing about the person. The service keeps only an anonymous count of fetches per card per day."
        case .pairedComputer: return "Swap the one-time code a person scanned or pasted for a key of this phone's own, sending the name they gave themselves, if any, and whether this is an iPhone or an iPad, to a computer on their own network. Then send a picture the wearer chose, with faces blurred and what they said about it, to that computer, ask it whether it is there, and collect the short messages left on it for the wearer, answering with their ids. A notification that something is waiting there has its words fetched the same way, by the app's notification extension."
        case .computerPush: return "Make, renew and remove an address at Avenkin's push service for each computer the wearer paired, while notifications from it are on: the token Apple gave this phone for notifications, whether it is one of Apple's development ones, and a key made for the address. The computer then calls that address when something is waiting, and Apple shows a fixed notification. No words, name, computer or account: the phone fetches the words from the computer itself."
        case .agentRelay: return "Make, check in with, renew the sign-in of and delete the mailboxes the wearer's own agents write to: an id, a public key and an owner token made for the mailbox, the one-time code an agent signs in with and a secret made for the mailbox (when an agent is added or signed in again), proof of a subscription (the App Store's signed transaction, or a team's licence code), the names of the tools the agent may use, whether it may hear why the wearer can't be reached, a fixed word for why the wearer can't be reached, and the ids of messages finished with and how each went. The answer says whether the agent signed in and the name it registered under. And a picture the wearer sends an agent, with faces blurred and what they said about it, sealed so that it opens only while that agent asks for it. Never the wearer's name for an agent, and nothing else they said, saw or wrote."
        case .offlineEndpointSync: return "Flush queued offline records to the configured sync endpoint."
        case .twitchChatSocket: return "Read and post broadcast chat messages."
        case .jobRecordingOfficeSync: return "Send a recorded job — its video, sound, timeline and transcript — to the organisation's own office, the one this phone is paired with."
        case .clawHubCatalog: return "Fetch the published skill-pack catalog."
        case .vaultPackCatalog: return "Fetch the published vault-pack catalog."
        case .playbookHTTPStep: return "Call the URL an active playbook step names, with variables the run has filled in."
        case .recipeAddOn: return "Call a public HTTPS host an installed add-on lists in its permissions, with the values the model filled into its parameters and, for an add-on allowed it, the approximate location."
        case .addOnAuthoringDocs: return "Read one public documentation page, at an address the model chose, while the assistant builds an add-on the wearer asked for."
        case .localizationCatalogDownload: return "Download an updated localization catalog."
        case .localModelRepositoryMetadata: return "Read a model repository's file listing before downloading weights."
        case .localModelDownload: return "Download on-device model weights in the background."
        case .ttsVoiceModelDownload: return "Download on-device neural voice model files."
        case .asrModelDownload: return "Download on-device speech-recognition model files."
        case .fingerspellingModelDownload: return "Download the on-device fingerspelling model files."
        case .searchModelDownload: return "Download the on-device search model that Field Assist's manual search can use, when the wearer chooses it."
        case .fhirExport: return "Write an export to the operator's own FHIR record system."
        case .fhirConnectionTest: return "Health-check the FHIR base URL the operator entered. The saved credential goes only to the address it was saved with."
        case .clinicStockRecord: return "Sign in to the clinic's own Microsoft 365, then add a clinic's stock rows — day, line, lot, kind, quantity, waste reason and a row key, never a person — to the two tables of the one workbook the clinic chose, and read them back to show the shared count."
        case .chatGPTOAuthToken: return "Exchange or refresh an OAuth token for the model provider account."
        case .googleOAuthToken: return "Exchange or refresh an OAuth token for the linked Google account."
        case .xaiOAuthToken: return "Discover the sign-in endpoints, then exchange or refresh an OAuth token for the xAI account."
        case .mcpGlassesListener: return "Serve the glasses MCP tool surface to a client on the wearer's own network."
        case .loopbackOAuthCallback: return "Receive the OAuth redirect on 127.0.0.1 during account linking."
        case .simulatedDisplayTestServer: return "Read the simulated Display's current frame from its test server on 127.0.0.1, in development-only Simulator builds."
        }
    }

    /// What can leave the device on this route. Inbound-only bytes are not listed except as
    /// `modelAsset`, which exists so asset downloads are visibly distinguished from content egress.
    var dataClasses: Set<NetworkDataClass> {
        switch self {
        case .deepgramLiveTranscription, .deepgramBatchTranscription, .deepgramDictation:
            return [.audio, .transcript]
        case .openAIDictation, .elevenLabsDictation:
            return [.audio, .transcript, .credential]
        case .elevenLabsSpeechSynthesis, .openAISpeechSynthesis, .xaiSpeechSynthesis,
             .geminiSpeechSynthesis, .murfSpeechSynthesis, .inworldSpeechSynthesis:
            return [.transcript, .credential]
        case .elevenLabsVoiceCatalog, .xaiVoiceCatalog, .murfVoiceCatalog, .inworldVoiceCatalog, .geminiSpeechModelCatalog,
             .geminiLiveModelCatalog, .providerModelCatalog,
             .gatewayConnectionTest, .fhirConnectionTest:
            return [.credential]
        case .openAIRealtimeSession, .openAILiveSession, .openAICompatibleRealtimeSession, .geminiLiveSession:
            return [.audio, .transcript, .frame, .credential]
        case .cloudTranslationCaptions:
            return [.audio, .transcript, .credential]
        case .llmCompletion:
            return [.promptText, .transcript, .frame, .healthFact, .contactData, .credential]
        case .intentClassification:
            return [.promptText, .credential]
        case .conversationRecallSummary:
            return [.transcript, .healthFact]
        case .webSearch, .newsHeadlines, .podcastDirectory:
            return [.promptText]
        case .aircraftOverhead, .aedDirectory:
            return [.location]
        case .currencyRates, .clawHubCatalog, .vaultPackCatalog, .weatherAttributionMark,
             .connectivityProbe:
            return [.telemetryFree]
        case .playbookHTTPStep:
            return [.promptText]
        case .recipeAddOn:
            // Coarse only (two decimal places, about 1 km), and only for an add-on whose sheet
            // said so; the parameters are model-written and pass the egress screen first.
            return [.promptText, .location]
        case .addOnAuthoringDocs:
            // The address is model-written; nothing else of the wearer's goes with it.
            return [.promptText]
        case .homeAssistantCommand, .homeAssistantEntityCache:
            return [.promptText, .credential]
        case .openClawSkillCatalog:
            return [.promptText, .credential]
        case .openClawGatewaySocket, .openClawBridgeRequest, .customAgentHarness:
            return [.promptText, .transcript, .frame, .credential]
        case .openClawEventStream:
            return [.credential]
        case .hermesBridgeSession:
            return [.transcript, .frame]
        case .hermesAgentAPI:
            return [.promptText, .transcript, .frame, .credential]
        case .mcpHTTPTransport:
            return [.promptText, .credential]
        case .expertBridgeWebhook:
            return [.transcript, .location]
        case .expertSignaling, .webRTCBrowserStreaming:
            return [.frame, .audio]
        case .jobRecordingOfficeSync:
            return [.frame, .audio, .transcript]
        case .workizAPI: return [.transcript, .healthFact, .credential, .contactData]
        // Part numbers, quantities, the chosen locations and the step keys. Business data, filed as
        // prompt text because a line's description may have been dictated. No customer details.
        case .squareStockAPI: return [.promptText, .credential]
        // The sheet's address (as good as a key for a link-shared sheet) or a token; no user content.
        case .supplierSheetLink, .supplierSheetAPI: return [.credential]
        case .supplierSheetToken: return [.deviceIdentifier]
        // The card's id, printed in the supplier's store: nothing about the person or the phone.
        case .supplierCard: return [.telemetryFree]
        case .licenceSeatLease: return [.deviceIdentifier, .credential, .workName, .workEmail, .workAccountID]
        case .companySignInToken: return [.credential]
        // The technician's own words about a machine, and the seat that signs them.
        case .teamLearningPortal: return [.transcript, .deviceIdentifier]
        case .pairedComputer: return [.frame, .promptText, .credential]
        case .computerPush: return [.credential, .deviceIdentifier]
        case .agentRelay: return [.credential, .deviceIdentifier, .subscriptionProof, .frame, .promptText]
        case .offlineEndpointSync:
            return [.transcript, .healthFact, .credential]
        case .twitchChatSocket:
            return [.transcript, .credential]
        case .localizationCatalogDownload, .localModelRepositoryMetadata, .localModelDownload,
             .ttsVoiceModelDownload, .asrModelDownload, .fingerspellingModelDownload, .searchModelDownload:
            return [.modelAsset]
        case .fhirExport:
            return [.healthFact, .credential]
        case .clinicStockRecord:
            return [.inventoryRows, .credential]
        case .chatGPTOAuthToken, .googleOAuthToken, .xaiOAuthToken, .mcpSignIn:
            return [.credential]
        case .mcpGlassesListener:
            return [.promptText, .frame]
        case .loopbackOAuthCallback:
            return [.credential]
        case .simulatedDisplayTestServer:
            return [.telemetryFree]
        }
    }

    var endpointClass: NetworkEndpointClass {
        switch self {
        case .deepgramLiveTranscription, .deepgramBatchTranscription,
             .deepgramDictation, .openAIDictation, .elevenLabsDictation,
             .elevenLabsSpeechSynthesis, .elevenLabsVoiceCatalog,
             .openAISpeechSynthesis, .xaiSpeechSynthesis, .xaiVoiceCatalog,
             .geminiSpeechSynthesis, .geminiSpeechModelCatalog,
             .murfSpeechSynthesis, .murfVoiceCatalog, .inworldSpeechSynthesis, .inworldVoiceCatalog,
             .openAIRealtimeSession, .openAILiveSession, .geminiLiveSession, .geminiLiveModelCatalog,
             .cloudTranslationCaptions, .llmCompletion, .intentClassification,
             .providerModelCatalog, .conversationRecallSummary, .connectivityProbe,
             .customAgentHarness, .expertBridgeWebhook, .expertSignaling,
             .offlineEndpointSync, .workizAPI, .squareStockAPI, .supplierSheetLink, .supplierSheetAPI,
             .webRTCBrowserStreaming,
             .fhirExport, .fhirConnectionTest, .clinicStockRecord:
            return .userConfiguredCloud
        case .chatGPTOAuthToken, .googleOAuthToken, .xaiOAuthToken,
             .localModelRepositoryMetadata, .localModelDownload, .ttsVoiceModelDownload,
             .asrModelDownload, .fingerspellingModelDownload, .searchModelDownload, .localizationCatalogDownload,
             .clawHubCatalog, .vaultPackCatalog, .weatherAttributionMark, .licenceSeatLease, .companySignInToken, .teamLearningPortal,
             .supplierSheetToken, .supplierCard, .agentRelay, .computerPush:
            return .firstPartyCloud
        case .webSearch, .newsHeadlines, .podcastDirectory, .currencyRates,
             .aircraftOverhead, .aedDirectory, .twitchChatSocket, .playbookHTTPStep, .recipeAddOn,
             .addOnAuthoringDocs:
            return .publicWeb
        case .homeAssistantCommand, .homeAssistantEntityCache, .hermesBridgeSession, .hermesAgentAPI,
             .mcpHTTPTransport, .mcpSignIn, .mcpGlassesListener, .jobRecordingOfficeSync,
             .openAICompatibleRealtimeSession, .pairedComputer:
            // The explicit compatible-server setting supports both LAN servers and TLS gateways.
            return .localNetwork
        case .loopbackOAuthCallback, .simulatedDisplayTestServer:
            return .loopback
        case .openClawGatewaySocket, .openClawBridgeRequest, .openClawEventStream,
             .gatewayConnectionTest, .openClawSkillCatalog:
            return .gateway
        }
    }

    var medicalPolicy: MedicalRoutePolicy {
        switch self {
        case .localModelRepositoryMetadata, .localModelDownload, .ttsVoiceModelDownload,
             .asrModelDownload, .fingerspellingModelDownload, .searchModelDownload:
            return .allowedLocalOnly(
                "The outbound half is a model identifier and a range request; no captured content leaves, and these downloads are what make on-device inference possible in the first place.")
        case .loopbackOAuthCallback:
            return .allowedLocalOnly(
                "An inbound listener bound to 127.0.0.1; the redirect never reaches a network interface.")
        case .conversationRecallSummary:
            return .notApplicable(
                "It owns no transport: it delegates to llmCompletion, which the model-routing policy already redirects to an on-device model instead of refusing. Blocking it would disable a feature whose bytes never leave the phone.")
        case .fhirExport, .fhirConnectionTest:
            return .notApplicable(
                "The destination is the operator's own record system, which is the point of the medical export; local-only governs third-party egress, not the covered entity's own write-back.")
        case .clinicStockRecord:
            return .notApplicable(
                "The destination is the clinic's own record system: a workbook in its own Microsoft 365, reached with its own user's sign-in. The rows are inventory only (ClinicalStockShareRow), and local-only governs third-party egress, not the clinic's own record.")
        default:
            return .blockedWhenLocalOnly
        }
    }

    /// Some routes are a distinct *purpose* riding another route's transport. They still need
    /// their own guard call — a wearer turning off cloud translation is not turning off the
    /// realtime session — but they own no `URLSession`, so the scrape will never see them.
    /// Naming the transport they borrow keeps that explicit instead of looking like an omission.
    var transportDelegatedTo: NetworkRoute? {
        switch self {
        case .cloudTranslationCaptions: return .geminiLiveSession
        case .openAICompatibleRealtimeSession: return .openAIRealtimeSession
        case .conversationRecallSummary: return .llmCompletion
        case .teamLearningPortal: return .licenceSeatLease
        case .supplierSheetToken: return .licenceSeatLease
        case .openClawEventStream: return .openClawGatewaySocket
        default: return nil
        }
    }

    /// The type that sends on this route when its transport is the embedded office engine rather
    /// than a `URLSession`. The scrape below looks for `URLSession` and its kin and so can never
    /// see such a route; naming the sender here is what keeps it from looking like an omission,
    /// and `NetworkRouteRegistryTests` checks that the type exists and calls the medical guard for
    /// this route. Nil for every route the scrape can see.
    var officeEngineSender: String? {
        switch self {
        case .jobRecordingOfficeSync: return "JobRecordingSyncService"
        default: return nil
        }
    }

    /// The type that sends on this route through the shared ``BoundedHTTPClient`` rather than a
    /// `URLSession` of its own. The hardened client is a shared transport the scrape deliberately
    /// does not attribute (it carries whatever its caller declares), so a route that rides it
    /// names its sender here, and `NetworkRouteRegistryTests` checks that the type exists and calls
    /// the medical guard for this route. Nil for every route the scrape can see.
    var boundedClientSender: String? {
        switch self {
        case .recipeAddOn: return "BoundedAddOnHTTPTransport"
        case .addOnAuthoringDocs: return "BoundedAddOnDocsFetcher"
        case .supplierCard: return "BoundedSupplierCardFetcher"
        default: return nil
        }
    }

    /// The types that actually own the transport for this route. `NetworkRouteRegistryTests`
    /// checks this against a scrape of the source tree, so the mapping cannot silently rot.
    /// Empty exactly when ``transportDelegatedTo`` names the route whose transport is borrowed,
    /// ``officeEngineSender`` names the type that sends over the embedded office engine, or
    /// ``boundedClientSender`` names the type that sends through the shared hardened client.
    var owningTypes: [String] {
        switch self {
        case .deepgramLiveTranscription: return ["DeepgramSTTService"]
        case .deepgramBatchTranscription: return ["DeepgramBatchService"]
        case .deepgramDictation: return ["DeepgramDictationService"]
        case .openAIDictation: return ["OpenAIDictationService"]
        case .elevenLabsDictation: return ["ElevenLabsDictationService"]
        case .elevenLabsSpeechSynthesis, .elevenLabsVoiceCatalog,
             .openAISpeechSynthesis, .xaiSpeechSynthesis, .xaiVoiceCatalog,
             .geminiSpeechSynthesis, .geminiSpeechModelCatalog,
             .murfSpeechSynthesis, .murfVoiceCatalog,
             .inworldSpeechSynthesis, .inworldVoiceCatalog: return ["TextToSpeechService"]
        case .openAIRealtimeSession: return ["RealtimeJSONSessionService"]
        case .openAILiveSession: return ["GPTLiveSessionService"]
        case .openAICompatibleRealtimeSession: return []
        case .geminiLiveSession: return ["GeminiLiveService"]
        case .geminiLiveModelCatalog: return ["GeminiLiveModelCatalog"]
        case .cloudTranslationCaptions: return []
        // A My Day card's draft (Plan KT P2): its own one-request route, no history or tools.
        case .llmCompletion: return ["LLMService", "DraftCloudTransport"]
        case .intentClassification: return ["IntentClassifier"]
        case .providerModelCatalog: return ["ModelFetcher"]
        case .conversationRecallSummary: return []
        case .connectivityProbe: return ["ConnectivityProbe"]
        case .webSearch: return ["WebSearchTool"]
        case .weatherAttributionMark: return ["WeatherAttributionMarkLoader"]
        case .newsHeadlines: return ["NewsTool", "NewsWatchSource"]
        case .podcastDirectory: return ["AppleLookupPodcastDirectory"]
        case .currencyRates: return ["CurrencyTool"]
        case .aircraftOverhead: return ["AircraftOverheadTool"]
        case .aedDirectory: return ["AEDFinder"]
        case .homeAssistantCommand: return ["HomeAssistantTool", "HomeAssistantRESTClient"]
        case .homeAssistantEntityCache: return ["HomeAssistantEntityCache"]
        case .openClawSkillCatalog: return ["OpenClawSkillsTool"]
        case .openClawGatewaySocket: return ["URLSessionGatewaySocket"]
        case .openClawBridgeRequest: return ["OpenClawBridge"]
        case .openClawEventStream: return []
        case .gatewayConnectionTest: return ["EditGatewaySheet"]
        case .hermesBridgeSession: return ["URLSessionHermesSocket"]
        case .hermesAgentAPI: return ["URLSessionHermesHTTPTransport"]
        case .mcpHTTPTransport: return ["HTTPTransport"]
        case .mcpSignIn: return ["URLSessionMCPAuthNetwork"]
        case .customAgentHarness: return ["CustomAgentHarness", "ClaudeTaskHarness"]
        case .expertBridgeWebhook: return ["WebhookExpertNotifier"]
        case .expertSignaling: return ["ExpertSignalingClient"]
        case .workizAPI: return ["URLSessionWorkizTransport"]
        case .squareStockAPI: return ["URLSessionStockSystemTransport"]
        case .supplierSheetLink, .supplierSheetAPI: return ["URLSessionSupplierSheetTransport"]
        case .supplierSheetToken: return []
        case .supplierCard: return []
        case .licenceSeatLease: return ["DeviceSeatHTTPClient"]
        case .companySignInToken: return ["URLSessionCompanySignInTransport"]
        case .teamLearningPortal: return []
        case .pairedComputer: return ["HTTPComputerClient", "CertificatePin"]
        case .computerPush: return ["HTTPComputerPushClient"]
        case .agentRelay: return ["HTTPAgentRelayClient"]
        case .offlineEndpointSync: return ["EndpointSyncSink"]
        case .webRTCBrowserStreaming: return ["WebRTCStreamingService"]
        case .twitchChatSocket: return ["URLSessionChatSocket"]
        case .jobRecordingOfficeSync: return []
        case .clawHubCatalog: return ["ClawHubService"]
        case .vaultPackCatalog: return ["VaultPackCatalogService"]
        case .playbookHTTPStep: return ["PlaybookStore"]
        case .recipeAddOn: return []
        case .addOnAuthoringDocs: return []
        case .localizationCatalogDownload: return ["LocalizationManager"]
        case .localModelRepositoryMetadata: return ["LocalModelRepositoryClient"]
        case .localModelDownload: return ["LocalModelBackgroundTransfer"]
        case .ttsVoiceModelDownload: return ["HuggingFaceModelInstaller"]
        case .asrModelDownload: return ["ASRModelBundle", "HuggingFaceModelInstaller"]
        case .fingerspellingModelDownload: return ["FingerspellingModelBundle"]
        case .searchModelDownload: return ["HuggingFaceModelInstaller"]
        case .fhirExport: return ["MedicalExportService"]
        case .fhirConnectionTest: return ["MedicalExportService"]
        case .clinicStockRecord: return ["URLSessionClinicWorkbookTransport"]
        case .chatGPTOAuthToken: return ["ChatGPTOAuthService"]
        case .googleOAuthToken: return ["GoogleOAuthService"]
        case .xaiOAuthToken: return ["XAIOAuthService"]
        case .mcpGlassesListener: return ["MCPGlassesServer"]
        case .loopbackOAuthCallback: return ["LoopbackCallbackServer"]
        case .simulatedDisplayTestServer: return ["SimulatedDisplayLab"]
        }
    }
}

/// The registry itself: lookups plus the short, justified exemption list the scrape test consults.
enum NetworkRouteRegistry {

    /// Types that hold a `URLSession`/`NWConnection` but originate no route of their own.
    /// Deliberately short — anything added here has to be a transport or an observer, never a
    /// feature that sends something.
    static let exemptTransportTypes: [String: String] = [
        "CloudProcessingLease":
            "Cancels previously authorized requests on withdrawal; it originates no feature request or endpoint.",
        "CloudProcessingTransferDelegate":
            "Enforces the recipient and live consent on an existing caller-declared route; it does not originate requests.",
        "CloudProcessingSocketAuthorization":
            "Holds a caller-created socket suspended until recipient-specific approval; the socket owner declares and medically guards its route.",
        "CloudProcessingConsent":
            "File-scope URLSession extension adds explicit recipient consent to caller-declared routes; each feature retains its medical and endpoint checks.",
        "URLSession":
            "The consentedData and consentedBytes extensions authorize caller-declared routes; the system session has no feature purpose of its own.",
        "BoundedHTTPClient":
            "Shared hardened transport. It carries whatever route its caller declares; guarding here would hide which feature actually sent the bytes.",
        "RealtimeWebSocketTransport":
            "Shared ordered WebSocket mechanics; the caller declares and guards its route, and start rechecks policy before opening the socket.",
        "RealtimeConnectionTransport":
            "Transport interface for the shared WebSocket engine and its deterministic test double; it originates no feature route.",
        "NetworkInterceptor":
            "A URLProtocol diagnostic observer. It re-issues a request another route already originated and guarded, so counting it again would double-count."
    ]

    /// Manifest declarations no single route owns, with why they are nonetheless correct.
    /// Kept short for the same reason as the transport exemptions: a list of excuses that grows is
    /// a manifest that has stopped describing the app.
    static let manifestDeclarationsWithoutADedicatedRoute: [String: String] = [
        "NSPrivacyCollectedDataTypeCoarseLocation":
            "WeatherKit rounds coordinates to approximately one kilometre before sending them to Apple; the shared locationCoordinate route category also covers precise coordinates on other tools, so both precision categories are declared.",
        "NSPrivacyCollectedDataTypeFitness":
            "HealthKit workout, step, heart-rate and sleep figures reach a provider inside llmCompletion's tool results rather than on a transport of their own, and only while Share Health Data with AI is on; the route records the clinical half of that payload as healthFact."
    ]

    /// Every `NSPrivacyCollectedDataType` the registry says the app must declare.
    static var requiredPrivacyManifestTypes: Set<String> {
        var types = Set(NetworkRoute.allCases
            .flatMap(\.dataClasses)
            .compactMap(\.privacyManifestType))
        // A search query is user content, but Apple has a narrower category for it and the app
        // sends one, so the narrower category is the honest declaration.
        if NetworkRoute.allCases.contains(.webSearch) {
            types.insert("NSPrivacyCollectedDataTypeSearchHistory")
        }
        return types
    }

    static func route(owningType: String) -> NetworkRoute? {
        NetworkRoute.allCases.first { $0.owningTypes.contains(owningType) }
    }

    static func routes(sending dataClass: NetworkDataClass) -> [NetworkRoute] {
        NetworkRoute.allCases.filter { $0.dataClasses.contains(dataClass) }
    }
}
