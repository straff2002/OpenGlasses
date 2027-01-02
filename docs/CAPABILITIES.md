# Avenkin capability guide

Practical examples, setup notes, and device requirements for the capabilities introduced in the [English README](../README.md) and [中文 README](../README.zh-CN.md).

[Talk](#talk-and-translate) · [See](#see-and-capture) · [Accessibility](#accessibility) · [Remember](#remember-and-recall) · [Act](#take-action) · [Work](#field-and-clinical-work) · [AI choices](#choose-your-ai) · [Devices](#devices-and-displays) · [Privacy](#privacy-and-control)

## Talk and translate

Use the microphone button, an enabled wake word, or Siri to start a request. Standard voice mode combines speech recognition, your selected AI model, and text-to-speech. [Realtime](compatible-realtime.md) offers saved OpenAI, Gemini, Qwen Omni, Qwen Audio (China API), Doubao and custom live models through a shared session engine. Add Model offers Chat and Realtime; ordinary chat also includes Qwen and Doubao API templates. Live features follow the selected protocol's capabilities; Qwen Omni supports images and app context updates, Qwen Audio supports text turns, and Doubao supports native speech for app announcements plus context updates. Qwen and Doubao live models are in beta.

### Make the assistant your own

In **Settings → Assistant → Personas**, give an assistant its own wake word, model, and prompt preset. For example, set up “Hey Jarvis” for short answers from a local model and “Hey Claude” for a cloud assistant. Wake words can listen together; saying an enabled wake word can also interrupt a spoken answer.

Prompt presets adjust the response style. Model routing can assign requests to your configured Fast, Balanced, or Best tier, or you can keep one model selected.

### Siri and shortcuts

Try “Hey Siri, ask Avenkin a question.” Siri prompts for the question, then returns the answer. Configure built-in actions and opt your own capabilities into **Settings → Tools & Skills → Siri & Search**. Photo and video actions are also available in Shortcuts, including for the Action button.

If Siri reports that the app is not running, enable **Settings → Assistant → Voice & Triggers → Open App for Siri Questions**. Available Siri phrasing depends on iOS and your language settings.

### Translation and captions

Try “Start translating Spanish to English,” then “Stop translating” when finished. Ambient captions provide a running transcript; compatible displays can show captions in the lens. Language coverage and offline availability depend on the selected speech and translation engines and downloaded language assets.

### Your language

The app is in English and 30 other languages and regional versions. Everyday spoken commands, such as stopping an answer, taking a photo, starting a new topic, turning captions on or off, and starting a live conversation, are understood in 28 languages. English commands work alongside them.

## See and capture

Camera-assisted questions use a captured image or a stream frame. A vision-capable AI model is needed to interpret scenes; text and barcode recognition also have on-device paths.

| Try saying | What it does |
|---|---|
| “What am I looking at?” | Ask the assistant about the camera view |
| “Save this card” | Extract contact details; native contact creation is not yet implemented |
| “Log this receipt” | Extract the merchant, total, and date for an expense note |
| “Add this event” | Read an event flyer and offer a calendar action |
| “Scan this code” | Recognize a QR code or barcode |
| “Coach my posture” | Start periodic spoken visual feedback |
| “What is this and what does it cost?” | Find the product from its barcode or the words on the pack, and say what shops list it at |
| “Tell me when it drops below $80” | Watch a product's price |
| “Will a 900 mm fridge fit in a 920 mm gap?” | Work out whether something fits, from the sizes you give |

**Prices** come from a web search and are said with the shop's name. A watched price is checked twice a day for 30 days. If Avenkin is closed, your phone decides when, so a check can be late. A drop found while you're away is a notification. See the list in **Settings → Everyday → Price Watches**.

**Sizes** need a unit, and Avenkin asks when one is missing. It uses the sizes you say, or ones it reads from a label and says back to you; it doesn't judge a size by eye. It can also work out a floor's area. On an open Field Assist job it can use sizes you saved by name.

Smart capture performs OCR on the phone, then passes extracted fields to the assistant. Note and calendar writes use separate tools and permissions; the current contacts tool only looks up existing contacts. Receipt extraction is not a dedicated structured expense store. Local OCR does not make the rest of a cloud-model conversation local.

The automatic “handle this” recommendation, review, confirmation and undo experience—including contact creation and structured expense/tracking records—is [planned in FH](plans/FH-handle-this-visual-actions.md). QR recognition exists today; the unified no-fetch preview-and-confirm flow is also planned.

Live coaching can also use cooking, guitar, climbing, sports, or a custom topic. Say “Stop coaching” to end it. The quality of visual responses depends on the view, lighting, and selected model.

### Photos, recording, and sharing

- Capture photos and record video with voice controls or app controls.
- Take wide photos with Meta glasses: say “take a landscape photo”, or choose Landscape under Photo Shape in **Settings → Devices & Privacy → Camera, Recording & Streaming**. In Photos, tap Edit, then Revert, to get the whole upright photo back.
- Keep audio recordings in one [recordings library](#recordings) for playback, transcripts and search.
- Configure an RTMP destination and stream key for broadcasting.
- Share video to a browser over WebRTC; remote expert sessions use the configured expert transport.
- Optionally read Twitch chat aloud during a broadcast, with rate and mentions-only settings.

Streaming destinations and remote expert connections need their own network configuration. [Build and service setup](BUILDING.md) covers the app settings; the repository includes a [WebRTC signaling server](webrtc/signaling-server.js) and [expert browser client](webrtc/expert-client.html).

## Accessibility

Reading Assistant and Blind Assistant are selectable live presets. Reading tools can extract text
from signs, menus and documents; visual descriptions require a capable model and usable camera view.
Try “Read this label” or “What does this sign say?” VoiceOver semantics, spoken feedback, Siri and
Action Button shortcuts are implemented, with availability depending on the selected mode and setup.

Accessibility features have no separate paid unlock. Cloud provider usage may cost money; professional
Field Assist and clinical features have their own access tiers. Accessibility access does not change
the project's commercial licence terms.

Descriptions can be incomplete or incorrect and are supplementary to existing mobility aids, not
clearance to move or cross a road.

### Live watch modes (Beta)

These use the camera during a live conversation. Choose one under **Live Mode** in **Settings →
Accessibility**, or where you pick the live model. The list shows only the modes the chosen model can run.

| Mode | What it does |
|---|---|
| Observation | Speaks up when something you need to know comes into view |
| Audio Description | Describes what is happening as it happens |
| Find Something | Looks for the thing you name, says where it is when it is seen, then stops looking |
| Silent | Watches and says nothing until you ask |

### Direction Sounds (Beta)

As you walk a route, a short sound shows which way it goes. Turn it on in **Settings → Everyday →
Walking Navigation**.

| Sound | Direction |
|---|---|
| One note | Straight on |
| Two falling notes | Left |
| Two rising notes | Right |
| Three low notes | Behind you |

It follows the way you are walking, not the way you are facing. No sound means it can't tell, for
example when you stand still. It doesn't know about traffic, crossings or anything in your way.

### Describe Screenshot (Beta)

Take a screenshot in any app and Avenkin says what is on it, through your glasses or headphones when
it can and in a notification when it can't. Set it up in **Settings → Accessibility → Describe
Screenshots**. On iOS 27 it can start by itself; on iOS 26 you run the Shortcut after taking the
screenshot. Every screenshot you take while it is on goes to the AI model you use, with everything on
that screen, so turn it off in Shortcuts before a screen you want to keep private.

### When you lose signal

With a model downloaded to the iPhone, ordinary voice questions can carry on when the connection drops.
A live conversation can carry on that way too, by voice only, and goes back to the live model when
the connection returns. iOS limits what a model on the phone can do
while the phone is locked, so keep the app open for camera questions answered on the phone. See [setup and
first use](BUILDING.md#availability-and-first-use) and [offline voice](#set-up-offline-voice).

## Remember and recall

Avenkin combines explicit notes, saved locations, conversation records, and an on-device knowledge graph so you can return to useful context later.

| Try saying | What it uses |
|---|---|
| “Remember my car is in lot B, level 3” | An object-memory entry, with location when permitted |
| “Where did I park?” | Your previously saved location |
| “Remember Sarah likes hiking” | A saved fact about a person |
| “Remember this scene” / “Remember this label” | A timestamped camera description and readable text in saved memory |
| “What model number was on that label?” | Search over previously saved scene text and descriptions |
| “What do I know about Sarah?” | Facts you have recorded |
| “Summarize the meeting” | Available ambient-caption history |
| “What did they just say?” | Recent audio, when memory rewind is enabled |

Scene memory saves text, not the photo, and follows the saved-memory switch, active persona,
storage limits, and Memory screen's review and forget controls. Text recognition runs on-device;
the scene description uses the selected supported cloud vision model. With Offline Mode enabled,
or when that description is unavailable, readable text can still be saved on its own. Local-model
scene descriptions are not yet supported by this action.

**Enable capture before you need recall.** Memory rewind uses an opt-in rolling audio buffer; it cannot recover speech from before buffering started. Meeting summaries need a captured transcript—start ambient captions before the conversation. Audio recording is a separate capture path with its own library.

### Recordings

**Settings → Devices & Privacy → Recordings** lists every recording. Record on the phone, or import an audio file. For a recording in Arabic, Czech, Dutch, Hebrew, Hungarian, Polish, Russian or Ukrainian, download that language under the recording to have it transcribed on your iPhone. Search the transcripts, or ask what was said; the answer names the recording and the time, and a button under a chat reply opens it there. Deleting a recording also removes it from these answers.

**On Apple Watch (Beta),** the watch app has its own Record button, and the iPhone doesn't need to be near. The recording moves to the phone when it is back in reach.

Rules on recording other people differ by place, so tell the people you record.

### Bring memory from ChatGPT or Claude

Open **Settings → Everyday → What Avenkin Remembers → Bring memory from another assistant**. Copy the request it gives you into your old assistant and paste back the answer, or choose an account export from ChatGPT or Claude. You review what was found and choose what to keep, and you can remove an import as a whole later.

### Trips and tours

A tour is a trip set up as stops, a day or a site each, with its own documents. Make one with **+ → New tour** in **Settings → Assistant → Personas**, then say “Next stop” or “Where am I in the tour?”

- Add flights and stays from a Wallet pass or a confirmation. Avenkin reminds you to check in, to leave for the airport and to check out.
- Add bookings to your calendar with a button; nothing is added unless you press it.
- Send a tour to someone as a file. You choose which documents and booking references go with it, and they open it in Avenkin with an AI of their own.

Local storage and local search do not determine where an AI answer is generated. If you choose a cloud assistant, retrieved context may be included in its request. Choose local engines when you want processing to stay on the phone.

## Take action

The assistant can call enabled tools as part of a conversation. Services and permissions determine which actions are available.

| Use case | Examples |
|---|---|
| Plan your day | Calendar, reminders, timers, notes, daily briefing, reminders when you get into or out of the car |
| Find your way | Directions, nearby places, saved locations |
| Stay connected | Contact lookup, calls, message and email workflows |
| Control your environment | Music, HomeKit, Home Assistant |
| Find information | Web search, weather, news, calculations, unit conversion, whether something fits a space |
| Extend the assistant | Siri Shortcuts, custom tools, MCP servers, OpenClaw |

**Changing your calendar:** say what to change and Avenkin finds the event by its name.

| Try saying | What it does |
|---|---|
| “Move my dentist appointment to Thursday at 3” | Moves it, keeps its length, and says if it overlaps something |
| “Make the review an hour long” | Changes the length; the title and place can change too |
| “Cancel lunch with Priya” | Asks first when other people are invited, because they may be told |
| “Undo that” | Puts back the last calendar change you made by voice, for 30 minutes |

For a repeating event it changes that one only, unless you say “and all the later ones”. It can't change an event someone else organised, or a calendar you can only read.

**Keep asking until it's done:** for something you mustn't forget, Avenkin can ask again and again.

| Try saying | What it does |
|---|---|
| “At 7:15 every weekday, keep asking until I've taken my tablets” | Asks at 7:15 and every 10 minutes for an hour |
| “Done” or “I've sent it” | Stops asking for that day |
| “Not today” | Stops for today; it asks again on the next day |
| “What are you set to keep asking about?” | Lists them and when each next asks |

It asks aloud when the app is running and you can hear it. Otherwise it's a notification with **Done** and **Stop for today** buttons, which come even when the app is closed. If you don't answer by the deadline it stops, and the evening check-in mentions it. See the list in **Settings → Everyday → Keep Asking**.

**Watch for something:** Avenkin can look out for news on a topic, or for something you're waiting on, and tell you when it turns up.

| Try saying | What it does |
|---|---|
| “Tell me when there's news about the ferry strike” | Tells you of new headlines, at most once a day |
| “I'm waiting on a letter from the council” | Tells you when it turns up in your calendar or Reminders |
| “What are you watching for?” | Lists them and when each was last checked |
| “Why did you tell me that?” | Says what you asked for and where it was found |
| “Stop watching the ferry news” | Removes it |

It doesn't look in your email or messages. It checks a few times a day; if Avenkin is closed, your phone decides when, so it can be late. For a check at a set time, add the **Avenkin Run Checks** Shortcut from **Settings → Everyday → Watching**. News isn't watched in Medical Compliance mode.

**Car reminders:** try “When I get out of the car, remind me to take the parcel in.” The first time, set up one automation in Apple's Shortcuts app for CarPlay or your car's Bluetooth; Avenkin tells you which.

**Buttons:** pair a small Bluetooth controller, then choose what each button does in **Settings → Assistant → Voice & Triggers → Buttons and Gestures**. Controller buttons work while Avenkin is open on screen. A Bluetooth media remote also works while the phone is locked.

### Your computer and your agents (Beta)

Turn on **Settings → Automation & Agents → Let Avenkin work on its own**. **Your computer** is then under Connected on that screen. For **Your agents**, also turn on **Connect your own agents** at the end of it.

**Your computer:** install [Avenkin Desk](https://avenkin.com/desk) on a Mac, Windows or Linux computer on the same network, and pair it under **Your computer** with the code it shows.

| Try saying | What it does |
|---|---|
| “Ask my computer whether the tests pass” | Puts the question to an open Claude Code or Codex session and says the answer |
| “Send this to my computer” | Sends one picture, with faces blurred, for an agent there to look at |

An agent on the computer can also ask you something partway through its work, and Avenkin sends back your answer. Questions and pictures go straight to the computer over your own network, encrypted. The agent then passes them to its own service. When something is waiting and Avenkin isn't open, the computer tells Avenkin's server only that something is waiting, so that your iPhone can show a notification.

**Other agents:** under **Your agents**, give an agent such as Claude or ChatGPT its own line to Avenkin, so it can leave you a message or a note. You choose the tools each agent may use. Messages wait at a relay on the internet, sealed so that only your phone can open them; the relay sees a message for the length of one request while it seals it.

**Approvals:** when an agent or the assistant asks before acting, you can approve, refuse, or choose **Always allow** for that kind of action. Locks, doors, garages and alarms always ask.

### Ready-made Shortcuts

**Settings → Automation & Agents → Shortcuts** has Shortcuts made for Avenkin, for things an app can't do by itself, such as setting a Focus or finding a note. Add one, and the assistant can use it when you ask.

### Connect your services

**Home Assistant:** add your instance URL and a long-lived access token in its service settings. Ask to list devices or control a configured entity.

**MCP:** add a compatible remote server URL and authentication in MCP settings, then discover its tools. Availability depends on the server's transport and authentication requirements.

**Custom tools:** map a named tool to a Siri Shortcut or a URL with parameter substitution. Voice-taught skills can save instructions for familiar phrases. Execution still depends on the underlying tools and permissions.

**Skill packs:** package reusable prompts, tools, and workflows. Start with [skill pack authoring](skillpack-authoring.md); maintainers can use the [catalog publishing guide](../skillpacks/README.md).

Review enabled tools and action confirmations in the app. Some communication actions open another app or a compose screen to complete the task.

Connections expose only the operations supported and authorised by that service. Broader enterprise
sign-in and independently usable connected business workflows are [planned in FG](plans/FG-workflow-vaults-and-enterprise-auth.md);
adding an MCP server does not automatically provide access to every feature of a business application.

## Field and clinical work

### Field Assist

Field Assist combines domain knowledge, guided procedures, session records, and remote expert escalation. Procedures can branch on reported readings or visual findings and provide source references alongside guidance.

Try “Start a refrigeration session,” report a reading, then use “Next step,” “Go back,” or “Repeat that.” Expert escalation requires an available expert and a configured connection.

| Access tier | Capability |
|---|---|
| Solo | Reference vaults and, with a subscription, starter vaults with your own manuals; guided procedures, domain calculators, session log, expert escalation |
| Team | Solo capabilities plus custom vaults and manuals, and audited export |
| Enterprise | Team capabilities with separately agreed commercial terms |

Use **Settings → Field Assist** to review access and activate a signed licence. Purchase and trial availability depend on the build and distribution channel. Contact [SKUNKWORKS NZ LIMITED](mailto:g@skunkworks.kiwi) for team or evaluation access.

For your own reference material, follow the [Field Assist vault guide](field-assist-vault-guide.md). It covers PDF, scanned manuals, EPUB, Markdown, and plain text, including source-page references. The [vault pack guide](../vaultpacks/README.md) covers packaging and publishing.

### Clinical recording controls

The Medical Compliance feature is an add-on to the Standard subscription. It provides protected recordings and transcripts, biometric access controls, audit records, retention settings, and FHIR, HL7, and PDF export options.

Its **Local LLM Only** setting enforces local model selection when Medical Compliance Mode is active. If no usable local model is available, the request is refused instead of sent to a cloud model. Speech is recognised only on the phone, so a language the phone can't recognise itself can't be spoken to Avenkin, and place search, travel times, directions, address look-ups and maps are off. Configure export destinations and retention to match the intended workflow; these are application controls, not a claim of regulatory certification.

## Choose your AI

Choose models under **Settings → Assistant → AI Models**. Speech recognition and spoken voice have separate service settings.

| Run the AI | Setup | Considerations |
|---|---|---|
| Cloud provider | Add provider credentials and select a model | Network access; provider terms and usage charges apply |
| On your iPhone | Download or import a compatible local model | No cloud API key; model size, memory, and capability must fit the device |
| On your server | Add a Custom (OpenAI-compatible) endpoint | Your iPhone must reach the server; speech services are configured separately |

Local inference includes MLX and a llama.cpp path for compatible GGUF models. Use the model manager to check downloads and memory fit. Vision and tool calling depend on the model; not every local model supports both. Models marked **Vision** in the list, such as Bonsai 2 4B and Qwen 3.5 0.8B, answer questions about photos on the phone.

### Set up offline voice

1. Download a compatible local AI model and select it.
2. Select the on-device speech recognizer and download its SenseVoice assets.
3. Select a local voice engine, such as NeuTTS or Kokoro with downloaded assets or the system voice.
4. Enable **Offline Mode** in tool settings to disable internet-dependent tools.
5. Try a voice request with the network disconnected before relying on the setup away from coverage.

Offline Mode is a tool control, not a replacement for selecting local AI and speech engines. Cloud live modes, web search, and remote integrations need a connection. Background availability varies by engine and iOS session state.

### Connect your own model server

Select **Custom (OpenAI-compatible)** and enter the server's base URL, such as `http://your-mac.local:11434/v1`. Fetch the available models or enter an ID. Supply authentication if your server requires it, and enable vision only for a model that supports images.

Use a reachable HTTPS endpoint or an allowed local hostname; iOS transport restrictions can block cleartext private-IP URLs. The model request goes to your server, while separately configured cloud speech or tools can still contact their providers.

## Devices and displays

The app targets **iOS 26+**; source builds require **Xcode 26+**. See [Building from Source](BUILDING.md) for dependency installation, personal signing, and Meta credentials.

| Device or surface | Role and limits |
|---|---|
| iPhone | Runs the app and models; provides microphone and camera fallback for phone-based use |
| Compatible Meta glasses | Hands-free audio and camera through the Meta integration; pair with Meta AI and complete registration and permissions |
| Ray-Ban Display | In-lens answers, captions, cards, and task controls on display-capable hardware |
| HeyCyan glasses (Beta) | Photos, and voice once they are paired as a Bluetooth headset in the iPhone's settings. A photo takes a few seconds and is small. No live video and no in-lens display. Connected from this app over Bluetooth when you press Connect, for as long as the app is running, with the phone locked too |
| EYEVUE glasses (Beta) | Photos, and voice once they are paired as a Bluetooth headset in the iPhone's settings. A photo takes about three seconds and is small (320×180), so fine print can't be read from it. No live video and no in-lens display. Connected from this app over Bluetooth when you press Connect, for as long as the app is running, with the phone locked too |
| Rokid Glasses (RV101) (Beta) | Text on the in-lens display and photos, connected through the Hi Rokid app. Voice uses Bluetooth. No live video |
| Other Bluetooth glasses | Voice only. You talk and listen through the glasses, and photos and video use the iPhone's camera. Paired in the iPhone's Bluetooth settings, like a headset |
| Even G2 glasses (Beta) | Text on the in-lens display, as one page of text, with a text brightness setting. No camera and no speaker: you talk and listen through the phone or earbuds, and photos and video use the iPhone's camera. Connected from this app over Bluetooth, for as long as the app is running, with the phone locked too. Can also be the display beside another family's camera |
| Apple Watch | Companion controls and status, including photo and video controls, map cards, and Today (Now Playing, the next of today's calendar items, today's weather) |
| CarPlay | Voice-assistant interface on the vehicle display |

**Choosing your glasses:** say which kind you have in **Settings → Devices & Privacy → Glasses**, or in the device step of first setup. The choice applies to the glasses screens at once and to the app's camera from the next launch. It is in the TestFlight beta, and the App Store version will have it too.

**Meta camera and display:** the camera and the in-lens display share one session with the glasses, so one does not shut the other out. Taking a photo can stop the display for a moment, and the app draws it again.

**HeyCyan, EYEVUE, Rokid, Even G2 and other Bluetooth glasses:** these need no Meta account and no Meta AI app. HeyCyan glasses talk to one app at a time, so close the HeyCyan app fully before connecting, and a photo waits while the glasses' microphone is in use. EYEVUE glasses are the same: close the EYEVUE app fully before connecting. Rokid Glasses need the Hi Rokid app installed and signed in on the same iPhone. Even G2 glasses talk to one app at a time too, so close the Even app fully before pairing, and both temples must be near and awake. If you own a pair, the [HeyCyan checklist](heycyan-hardware-validation.md), the [EYEVUE checklist](eyevue-hardware-validation.md), the [Rokid checklist](rokid-hardware-validation.md) and the [Even G2 checklist](even-g2-hardware-validation.md) say what to try and what to send back.

**Even G2:** the app signs in to both temples and draws text on the right one's page, written from the vendor's published protocol material ([what the app sends](even-g2-protocol.md)). Temple taps are read during pairing only; they do not yet move through a menu. The glasses' own microphones are not used.

Camera availability depends on SDK and glasses firmware compatibility, registration, permissions, and session state. The [troubleshooting guide](BUILDING.md#troubleshooting) covers common connection and camera failures.

## Privacy and control

- **Tool switches:** choose which capabilities the assistant can use.
- **Prompt inspection:** review the system prompt and supplied context.
- **Network activity:** inspect recorded requests and their categories.
- **Offline configuration:** choose local engines and disable network-dependent tools.
- **Capture controls:** explicitly enable recording, captions, or memory rewind for their respective features.
- **Regions and the EU AI Act:** the App Store version will be offered in every EU and EEA country except France, and works the same in every region, except that a new install in the EU or EEA starts with Blur Bystander Faces on; it does not recognise people by their faces; Social mode describes visible cues and never guesses feelings; files the assistant helped write are marked as AI-generated; and organisations have a [deployer information sheet](deployer-information-sheet.md).

The app includes Meta SDK telemetry opt-out configuration and a telemetry-blocking layer. That does not eliminate the connections needed for Meta registration or services you choose to use.

Cloud models, cloud speech, remote tools, and broadcasts each have their own data path. Review the selected services as well as where notes and recordings are stored.

Use this checklist when choosing a setup:

| Component | What to check |
|---|---|
| Camera/text | Whether captured images or extracted text are sent to the chosen model; local OCR alone does not keep subsequent requests local |
| Speech recognition | Which recognizer receives microphone audio and whether its language assets work offline |
| AI responses | The selected cloud provider, your server or a compatible model on the iPhone |
| Spoken voice | Whether synthesis uses downloaded/system voices or a remote service |
| Tools and sharing | Destinations for search, connected services, broadcasts and exports |

Network Activity shows observed requests; some SDK-internal traffic may not appear, so an empty
list does not prove that no data left the device. A guided in-app processing/readiness summary is
[planned under FF](plans/FF-blind-assistant-readiness.md). Choosing another AI does not remove Meta
registration or companion-app requirements. Provider credentials and subscription support depend
on the selected connection; do not assume a personal chat subscription supplies an API key.
