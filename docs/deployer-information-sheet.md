# Avenkin at work: information for organisations

*Avenkin · for an employer, clinic or other organisation that gives Avenkin to its staff · December 2026*

This sheet is for an organisation that puts Avenkin in the hands of its staff, in the EU or anywhere else. It says what the assistant is, where data can go, what the EU AI Act asks of you today, and how to set the phones up. It describes the app as it is; it is not legal advice.

## 1. What the assistant is, and where data can go

Avenkin is an AI assistant on an iPhone, used by voice, on screen, from an Apple Watch or through compatible smart glasses. It answers questions, looks through the camera when asked, searches your own manuals in Field Assist, and writes job records, notes and transcripts.

**The answers come from an AI model, and the phone decides which.** Either the wearer picks a provider and enters their own key, or your organisation's profile names the provider and model (never the key). The app can use about a dozen cloud providers, among them Anthropic, OpenAI, Google Gemini and Mistral AI, or a server you run yourself. A provider receives the request, the recent conversation, a camera image when the wearer asks about what they are looking at, and the results of any tools the assistant used to answer.

**Some of it can stay on the phone.** On-device AI models, speech recognition and voices keep those steps on the phone, and with an on-device model the conversation does not leave it. In Medical Compliance mode, "Local LLM Only" refuses a request rather than send it to the cloud, recognises speech only on the phone, and turns off what comes from Apple Maps.

Other services are used only once someone sets them up: a natural voice (such as ElevenLabs, Murf or Inworld), telling speakers apart (Deepgram), web search, live streaming, and remote expert calls through a signalling server your organisation runs. The [privacy notice](https://avenkin.com/privacy.html) lists every one, with what it receives and when.

## 2. What the EU AI Act asks of you today

An organisation that uses an AI system in its work is a "deployer" under the Act. For Avenkin as it is today, that means two things.

- **Support AI literacy (Article 4).** Take reasonable steps so that the people who use the assistant understand what it is and where it falls short: an answer can be wrong, it can misread a manual page or a gauge, safety and first-aid assessments are advisory, and what is said can go to a cloud provider. This is a duty to make a reasonable effort, not to pass a test. A short briefing at hand-over, with this sheet and the vault guide, is a fair start. Keep a note of what you did.
- **Tell people exposed to emotion recognition (Article 50(3)).** No feature in the app infers emotions, so this duty does not arise. Social mode in Assistive Mode describes only visible cues: the person's expression, where they are looking, their posture and what they are doing. It does not say how they feel or what they intend, and the app checks every answer and holds back any that names a feeling. Social mode is available to your staff as it is to anyone else, and they can turn it off in Settings › Accessibility.

Two other transparency duties are the app's, not yours, and they are done. **Telling people they are talking to an AI:** the assistant introduces itself as Avenkin AI, says "Connecting to Avenkin AI" each time it starts (your profile can make sure it always does), and says it is an AI whenever asked. A translation played from the phone's loudspeaker tells the other person, once, that it is an AI translation. **Marking what the AI made:** PDFs the assistant helped write, clinical exports, recordings that may contain its voice and the text it saves all say so in the file. The privacy notice lists the markers.

## 3. One rule: no AI output in performance figures

Do not let anything a model produced feed a performance figure, a ranking, a shift or job allocation, or a disciplinary decision.

The reason is the law's list of high-risk uses. From 2 December 2027, an AI system used to allocate work by people's behaviour or traits, or to monitor and evaluate how staff perform and behave, is high-risk (Annex III, point 4(b)). That brings heavy duties for you and for us. Avenkin does none of this: it scores, ranks and tracks nobody, and the records it produces are records of the work, sent by the technician. Counting jobs from those records yourself is an ordinary employment and data-protection matter. Asking a model to score or rank people from them would turn it into the high-risk case.

## 4. What your organisation receives, and what it never does

Everything below goes only to addresses and systems you set up, apart from the support reports that can be addressed to us, as the table says.

| Record | When it comes to you |
|---|---|
| Job report (work order PDF and data file) | When the technician sends it, or straight away to your office endpoint if you set one. The work order never contains the conversation. |
| Transcript of the job | Only where your rule says. Your profile decides whether reports to your office always or never carry it, and can forbid transcripts going to customers. |
| Help request | When the technician asks for help. It can carry a transcript and their location, to the notification address you set. |
| Support report | Only when someone makes and sends one. On your phones, a report with conversations or jobs is addressed to your support address, or else your job-report office. With neither, it can only be shared or saved. The app doesn't address it to us, even if one of those addresses is ours. Three kinds of report are different. Technical details have no conversations, jobs, documents, photos or names. They're addressed to your support address, or to us if you have none, never to your job-report office. The technician can choose us for them instead. After the app closes unexpectedly, the report it offers is addressed to your support address. If you have none, it's addressed to us with technical details only. Pilot reports, if turned on, are addressed to the contacts saved on the phone; if we're one of them, we're sent that day's conversations and jobs, except in Medical Compliance. One of our addresses doesn't count as your support address. The technician can change the address in Mail, share or save the file, or copy text from the report. |
| Recorded job | If you use Avenkin Office and allow it: video and audio of a job the technician chose to record, after a recording consent. You can require faces blurred first, keep it off mobile data, or forbid recording. |
| Live expert call | Camera and sound to the expert, through your signalling server, only while the call runs. Never in Medical Compliance mode: a help request still goes out, and the expert gets the job record. |
| First-aid triage | Never. Camera triage is for personal use and is not offered in Field Assist editions or on a phone your profile manages. First-aid coaching, the spoken protocols, is, and it keeps no record. |

What you never receive, because nothing collects it: a continuous feed of location, camera or captions, or a productivity score or ranking. The person's activity trail, conversation history, memories and AI request records aren't collected from the phone either. But a support report someone sends you can include conversations and AI request records, and a report about a day also has that day's activity trail. Apart from support reports sent to us, none of the records above passes through us, and we keep no copy of them. The one piece of a technician's work that does pass through us is a team learning, described next.

**The one service we run is the licence service.** It holds your licence and its seats, the settings and vaults you publish to your phones, the manuals you upload (published encrypted, so only your phones can open them), your invoices, and the sign-ins of the people who manage your organisation in the portal. Each phone fetches your licence, settings and vaults from it when the app opens. If your licence counts seats, the phone also checks its seat about once a day. That check sends an enrolment id, a key made for that phone, the app build, your profile id, and which of your vaults and which version of your settings the phone has. That check never sends a name, device model, location or anything from the person's work. One thing from the work does go through the service: if your vaults come from the portal, a team learning a technician files is sent to your administrator for review there, with the job number, the machine, the technician's name as your team sees it, what they found, and the symptom and fix (never a photo, reading, customer or site), and the service holds it for that review. It is never sent in Medical Compliance mode or with Local LLM Only on. The service keeps no IP addresses. Connections to it pass through Cloudflare.

## 5. Pinning settings with an organisation profile

An organisation profile is a signed document we prepare with you. Each phone enrols from it by a QR code or link, and the technician sees what it sets before accepting. It may only touch a fixed list of settings, and **each one moves in one direction only**, towards more privacy or more disclosure. A profile that tries the other way is refused for that setting. A pinned setting is shown on the phone with your organisation's name and cannot be changed there.

| Setting | Profile key | Can be pinned |
|---|---|---|
| "Connecting to Avenkin AI" at voice startup | `aiConnectionCueEnabled` | On only |
| Bystander face blur | `privacyFilterEnabled` | On only |
| Agent mode | `agentModeEnabled` | Off only. While it is off, no remote command runs at all. |
| Remote commands: status (observe), speak and display (output), camera, recording and transcript (capture) | `remoteInvokeObserveEnabled`, `remoteInvokeOutputEnabled`, `remoteInvokeCaptureEnabled` | Off only. Capture is off by default and always asks first. |
| The phone's local agent server | `mcpServerEnabled` | Off only |
| Vaults that aren't signed | `organizationAllowsUnsignedVaults` | Off only |
| Signed job files only | `organizationRequiresSignedJobFiles` | On only |
| Customer sign-off on a job | `organizationRequiresCustomerSignOff` | On only |
| No transcript to customers | `organizationForbidsCustomerTranscript` | On only |
| No job recording | `organizationForbidsJobRecording` | On only |
| Faces blurred before a recording goes to the office | `organizationRequiresBlurBeforeOfficeSync` | On only |
| No recording sent over mobile data | `organizationForbidsRecordingSyncOnCellular` | On only |
| No van stock kept on the phone | `organizationForbidsVanStock` | On only |
| Where stock is kept, which sets the words the assistant and the Stock screen use | `organizationStockPlace` | Set and locked to one of `van`, `truck`, `store`, `warehouse` or `stock` (any other place). Any other value is refused. |
| Whether the stock list is a clinic's: the assistant and the Stock screen speak of doses given and wasted, by lot. It is a stock record, never the patient's immunisation record | `organizationStockClinical` | Set and locked to `true` or `false`. Anything but a true/false value is refused. |
| The business's own stock system: on or off, which system, whether parts used go back and under which reason | `stockSystemEnabled`, `stockSystemConnector`, `stockSystemSendBack`, `stockSystemAdjustmentReason` | Set and locked. The system must be one this version offers (`square`), and the reason one of `internal_use`, `waste` or `damage`. A profile never carries the key: it is pasted on the phone, behind the administrator's passcode on a managed phone. |
| Tables read from a picture give no value until checked against the page | `organizationRequiresTableChecks` | On only |
| Procedures run without the assistant: the phone's step screen, the rules and its own voice, never a model choosing a route | `organizationRunsProceduresWithoutAssistant` | On only |

While it is in place the profile also sets your organisation's name, report recipients and channel, whether office reports carry the transcript, the key your job files are signed with, your colour, whether the assistant looks up tool definitions on demand (`organizationToolDefinitionsMode`: automatic, always or never), and the experts your technicians can call (`organizationExperts`: name, number or FaceTime handle, specialties, staff or contracted, on-call hours, and for a contracted expert the rate used on statements, never charged), and what a job sent to an expert carries: the conversation (`expertHandoverTranscript`: include, ask or never; without it, on for your own list and off for a technician's own additions), the site's address for your own staff experts (`expertHandoverIncludesAddress`; otherwise the town only, and never the customer's name or contact), and how long the expert's app keeps it (`expertHandoverRetentionDays`, 1 to 30, default 30), and whether the customer's report shows an expert's time and name (`customerReportShowsExpertTime`; off by default, when the customer's report shows an expert's coaching as work done with no name, and never a rate). It can name the AI provider and model, lock whole groups of settings and close tools in a Field Assist edition, and give starting values the technician may change later (Field Assist on, the default vault and mode, the support address).

A profile written before 13 November 2026 may still pin `faceRecognitionEnabled` off. Face recognition has since been removed from the app, so the phone still accepts that profile, applies everything else in it, and lists that one setting as retired.

## 6. What a technician can switch off themselves

Anything below can be switched off on the phone without asking anyone, unless your profile has pinned it the other way.

- **Bystander face blur:** Settings › Devices & Privacy › Hardware & Privacy.
- **First-Aid Coaching and Triage:** Settings › Everyday › Health & Fitness, or Settings › Devices & Privacy › Health & Fitness where Everyday isn't shown.
- **"Connecting to Avenkin AI":** Settings, under Voice.
- **Any single tool:** the Tools list in Settings.
- **Agent features:** Agentic Features in Settings.
- **The assistant's voice in recordings and streams:** "Include Assistant Voice", off unless switched on.

What stays on the phone whatever is switched on: conversation history, memories, notes, the 14-day record of AI requests (no conversation, but it does keep web search queries and what they returned, manual citations, and what a manual lookup, table lookup or rule chain was asked and answered, with the manual's own text replaced by a count), and recordings until someone sends one. The technician can delete each of these in the app.

## 7. Where to read more

- The [privacy notice](https://avenkin.com/privacy.html): every service, what it receives, how AI-made files are marked, and the rights of the people using the app, including under the GDPR.
- The [support guide](support-reports-guide.md): setting the support address, and what a support report contains.
- The [vault guide](field-assist-vault-guide.md): building a vault from your manuals and sending job reports.
