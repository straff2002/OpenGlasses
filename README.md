# Avenkin

### Your AI. Your terms.

Avenkin is a private AI assistant that works for you, not for a platform: your choice of AI, your memory on your device, on your iPhone, through headphones or AirPods, from your watch or with your glasses.

**On your iPhone, through headphones or AirPods, from your wrist, or hands-free with glasses.**

Ask about what you see, translate a conversation, remember the details, and get things done. With the [on-device setup](#offline-ai-right-on-your-iphone), the conversation runs offline on your iPhone.

[Get started](#quick-start) · [Explore capabilities](docs/CAPABILITIES.md) · [Accessibility](docs/CAPABILITIES.md#accessibility) · [For teams](#expertise-where-the-work-happens) · [简体中文](README.zh-CN.md)

---

## A little help, right when you need it

### See it. Understand it. Act on it.

Read a sign, ask about a piece of equipment, or extract the details from a business card. Avenkin brings the camera into the conversation, with scene descriptions, text recognition, smart capture, and live visual coaching. Give it the sizes and it works out whether something fits. It can also look up a product and watch its price.

*“What am I looking at?” · “Save this card.” · “Will a 900 mm fridge fit in a 920 mm gap?”*

[Explore vision and capture →](docs/CAPABILITIES.md#see-and-capture)

Automatic “handle this” suggestions, native contact creation and a shared confirm-and-undo flow are [planned](docs/plans/FH-handle-this-visual-actions.md).

### Reading and visual assistance by voice

Reading Assistant and Blind Assistant presets support spoken reading and descriptions. Accessibility features have no separate paid unlock; selected AI providers may still charge for usage. VoiceOver support, Siri and Action Button shortcuts provide ways to operate the app.

With a live model that can see, four modes watch through the camera:

- **Observation** speaks up when something you need to know comes into view.
- **Audio Description** describes what is happening as it happens.
- **Find Something** looks for the thing you name and says where it is.
- **Silent** watches and waits for you to ask.

On a walk, Direction Sounds uses short tones to show which way the route goes. The Describe Screenshot Shortcut describes a screenshot as soon as you take it.

Validation of complete independent setup and daily use with blind participants is still pending. Automatic offline takeover and reliable pocketed-phone local vision are not yet established. [See current capabilities and limits →](docs/CAPABILITIES.md#accessibility)

### Keep the conversation flowing

Ask a quick question or settle into a live voice conversation. Translate spoken language, follow along with captions, and switch between assistants with their own voices, models, and wake words. Start with your voice, Siri, or a tap.

The app is in English and 21 other languages and regional versions, and understands everyday spoken commands in 20 languages.

*“Start translating Spanish to English.” · “Hey Jarvis…”*

[Explore voice and translation →](docs/CAPABILITIES.md#talk-and-translate)

### Remember the details that matter

Save where you parked, keep notes about people and places, and turn captured conversations into meeting notes. With memory rewind enabled, catch up on what was just said. Your saved context becomes something you can ask about later.

- **Recordings in one place.** Record on your phone or Apple Watch, or bring in audio from another app. Search the transcripts, or ask, and the answer names the recording and the time.
- **Bring what your old assistant knows.** Import memory from ChatGPT or Claude. You review it and choose what to keep.
- **Trips and tours.** Build a tour from your own documents, keep flights and stays with it, get reminders in time, and send the tour to family as a file.

*“Remember my car is in lot B, level 3.” · “What did they just say?”*

[Explore memory and recall →](docs/CAPABILITIES.md#remember-and-recall)

### Say it. Get it done.

Check your calendar, set a reminder, find directions, control your music, or turn on the lights. Connect Home Assistant, Siri Shortcuts, MCP tool servers, and OpenClaw to bring your own services into the conversation. Teach the assistant a routine, then call it by name.

Set a reminder for when you get into or out of the car. Add ready-made Shortcuts for things an app can't do by itself, such as setting a Focus or finding a note. Use a small Bluetooth controller for the actions you choose.

*“What's on my calendar?” · “Turn on the living room lights.”*

[Explore actions and integrations →](docs/CAPABILITIES.md#take-action)

### Reach your computer and your agents

[Avenkin Desk](https://avenkin.com/desk) links your phone to a coding agent on your Mac, Windows or Linux computer. Ask an open Claude Code or Codex session a question and hear the answer, send it a picture with faces blurred, or let it ask you something partway through. This goes over your own network, encrypted.

You can also give an agent such as Claude its own private line to Avenkin, so it can leave you a message or a note. You choose what each agent may do.

*“Ask my computer whether the tests passed.” · “Send this to my computer.”*

[Get Avenkin Desk →](https://avenkin.com/desk)

### Share your point of view

Capture photos and video by voice, broadcast over RTMP, or share a live view in a browser over WebRTC. Compatible display glasses can put answers, captions, and the next task in your line of sight.

[Explore capture →](docs/CAPABILITIES.md#see-and-capture) · [Check display support →](docs/CAPABILITIES.md#devices-and-displays)

## Your assistant. Your choice.

Use a cloud model, run a model on your own server, or keep the voice loop on your iPhone. Avenkin lets you choose the AI, speech recognition, and spoken voice separately—and route different requests to different models.

### Offline AI, right on your iPhone

Take your assistant beyond Wi-Fi and mobile coverage. Run compatible local models with **Apple MLX** or **llama.cpp**, including support for importing **GGUF** models. Pair them with **SenseVoice** speech recognition and **Kokoro** voices for an on-device voice conversation—no cloud API key required.

Download the models once, select the local engines, and enable Offline Mode for tools. Some of the models you can download also answer questions about photos. Model fit and performance depend on your iPhone; vision and tool calling depend on the selected model. Connected services still need a network.

You also control which tools are enabled, inspect the context sent to the assistant, and review network activity.

Check AI, speech recognition, spoken voice and remote tools separately: selecting a local model alone does not make the whole conversation local. With Meta glasses, choosing another AI still uses Meta's glasses integration and setup.

[Choose your AI →](docs/CAPABILITIES.md#choose-your-ai) · [Privacy controls →](docs/CAPABILITIES.md#privacy-and-control)

## Your glasses, too

Avenkin isn't tied to one maker of glasses. Say which kind you have in **Settings → Devices & Privacy → Glasses**, or when you first set up the app.

| Glasses | What you get |
|---|---|
| **Meta glasses** (Ray-Ban, Oakley) | Photos, live video and voice, linked through the Meta AI app. Ray-Ban Display adds answers, captions and task controls in the lens. |
| **HeyCyan glasses (Beta)** | Photos, and voice once they are paired as a Bluetooth headset. A photo takes a few seconds. Connected from Avenkin over Bluetooth while the app is open. No live video. |
| **EYEVUE glasses (Beta)** | Small photos, and voice once they are paired as a Bluetooth headset. A photo takes about three seconds. Connected from Avenkin over Bluetooth while the app is open. No live video. |
| **Rokid Glasses (Beta)** | Text in the lens and photos, connected through the Hi Rokid app. Voice over Bluetooth. No live video. |
| **Even G2 glasses (Beta)** | Text in the lens, connected from Avenkin over Bluetooth while the app is open. No camera and no speaker: you talk and listen through the phone or earbuds, and photos and video use your iPhone's camera. |
| **Other Bluetooth glasses** | Voice. You talk and listen through the glasses, and photos and video use your iPhone's camera. |

We run Meta glasses ourselves. HeyCyan, EYEVUE, Rokid, Even G2 and other Bluetooth glasses have not been on hardware of our own yet, so a report from someone who owns a pair is how they get checked. The [HeyCyan checklist](docs/heycyan-hardware-validation.md), the [EYEVUE checklist](docs/eyevue-hardware-validation.md), the [Rokid checklist](docs/rokid-hardware-validation.md) and the [Even G2 checklist](docs/even-g2-hardware-validation.md) say what to try and what to send back.

The choice of glasses is in the TestFlight beta, and the App Store version will have it too. Glasses are optional: Avenkin also works with just your iPhone.

[Compare devices and displays →](docs/CAPABILITIES.md#devices-and-displays)

## Expertise where the work happens

**Field Assist, powered by Avenkin,** puts procedures and reference knowledge within speaking distance. Follow guided steps, report a reading, look up a fault, and bring in a remote expert when the job needs another pair of eyes.

Teams can add their own manuals and knowledge vaults for answers with source references and exportable session records. Clinical recording features add biometric access, retention controls, audit records, and medical export options.

These features have separate access tiers. [Explore professional capabilities](docs/CAPABILITIES.md#field-and-clinical-work), [build a field knowledge vault](docs/field-assist-vault-guide.md), or [contact SKUNKWORKS NZ LIMITED](mailto:g@skunkworks.kiwi) about team access.

Security, privacy and AI engineering is documented against SOC 2, ISO 27001, ISO 27701, ISO 42001 and the EU AI Act in [the compliance plans](docs/plans/EP-compliance-programme.md) and [the October 2026 review](docs/eu-ai-act-review-2026-10.md).

## Quick Start

Start on an **iPhone running iOS 26+**; the phone is enough on its own. Add **smart glasses** to go hands-free: Meta, HeyCyan, EYEVUE, Rokid, Even G2, or any Bluetooth pair for voice.

Avenkin is in beta. The quickest way in is TestFlight, Apple's app for pre-release builds; building from source is the route for contributors. See [availability and the first-use checklist](docs/BUILDING.md#availability-and-first-use) before starting.

1. **Install the app.** [Join the beta on TestFlight](https://testflight.apple.com/join/1dcAytte), or follow the [source setup guide](docs/BUILDING.md) for Xcode 26+, dependencies, signing, and Meta developer configuration.
2. **Choose your AI.** Open **Settings → Assistant → AI Models** and connect a provider or download a compatible local model.
3. **Add glasses, if you use them.** Choose your kind in **Settings → Devices & Privacy → Glasses** and follow the steps there. Meta glasses pair in the Meta AI app, need developer setup, then connect and get camera access in Avenkin. [The other kinds](#your-glasses-too) connect over Bluetooth or through Hi Rokid, with no Meta account.
4. **Start talking.** Enable listening and say **“Avenkin”**, or tap the microphone. Try asking about something in front of you.

Camera and display features depend on the device and SDK support. Ray-Ban Display, Rokid Glasses and Even G2 glasses have an in-lens display path. See [device notes](docs/CAPABILITIES.md#devices-and-displays) before choosing a setup.

**Where it's available.** Avenkin is listed in every EU and EEA App Store storefront except France, and works the same in every region; see [Jurisdictions and legal basis](privacy.html#jurisdictions) in the privacy notice.

## Go further

| Make it yours | Start here |
|---|---|
| Explore features, examples, and configuration | [Capability guide](docs/CAPABILITIES.md) |
| Build, configure, or troubleshoot the app | [Building from source](docs/BUILDING.md) |
| Bring your own field manuals and procedures | [Field Assist vault guide](docs/field-assist-vault-guide.md) |
| Create reusable assistant capabilities | [Skill pack authoring](docs/skillpack-authoring.md) |
| Publish packs | [Skill packs](skillpacks/README.md) · [Vault packs](vaultpacks/README.md) |
| Explore engineering work and future plans | [Development plans](docs/plans/README.md) |

## Build with us

Contributions are welcome—from new tools and integrations to better local inference, translations, and everyday usability. Fork the project and open a pull request.

Found a security defect? Please report it privately—see [SECURITY.md](SECURITY.md) for the channels, the response targets and the safe-harbour terms.

Avenkin is **source-available under [BSL 1.1](LICENSE)**, with non-commercial use permitted and a stated change date of March 24, 2030 to Apache 2.0. Commercial use requires a separate licence: [g@skunkworks.kiwi](mailto:g@skunkworks.kiwi).

Built by [Skunk0](https://github.com/straff2002) at **SKUNKWORKS NZ LIMITED**. Independent of Meta, Rokid, HeyCyan, EYEVUE, Even Realities and Anthropic.
