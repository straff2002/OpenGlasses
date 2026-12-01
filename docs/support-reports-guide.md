# Transcripts and support reports

*Avenkin · a guide for support · December 2026*

## First: set the support email

Do this once on each phone, so reports come to you.

1. Open **Settings** → **Advanced & Support**.
2. In **Support email**, type the address reports should go to, for example *support@yourcompany.com*.

On a company phone, reports with conversations or jobs are addressed to your company. If the support email is empty, they're addressed to the first office address that receives job reports. If there isn't one, the email button is hidden and the report can only be shared. Your company's setup can fill the address in for you.

**The developer's addresses aren't used.** On a company phone, a support email or office address at *avenkin.com* or *skunkworks.kiwi* counts as not set, so the next office address is used, or none. **Settings** says this under the support email, and shows where reports go instead.

**What counts as a company phone.** A phone counts if any of these is true:

- It has been set up by a company. This still counts if the setup has lapsed or can no longer be verified.
- It has a company licence code, even an expired one, and even if its owner has since bought Field Assist. To remove an old code, open **Settings** → **Field Assist** and tap **Remove Licence**. The jobs stay on the phone. If nothing else makes it a company phone, its reports, including ones with those jobs, can then be addressed to the app's developer. The app tells you this and asks before it removes the code.
- It hasn't finished leaving a company.

**In Medical Compliance**, reports with conversations or jobs are never addressed to the developer, on any phone. A personal phone uses the support email, unless it's the developer's. Otherwise, the report can only be shared.

Two reports are different:

- **The report offered after the app closes unexpectedly** is addressed to the support email if one is set. Otherwise it's addressed to the developer, never to the job-report office. On a company phone, or in Medical Compliance, the developer's own address doesn't count as a support email, and a report addressed to the developer has technical details only: where the app closed, the screens last open, the app's events and details about the phone and glasses. It has no conversations, jobs, documents or names. Tools and models somebody named themselves are shown as "custom". It includes the phone's language and region, App Store country and time zone, but not its location.
- **Pilot reports**, if turned on, go to the pilot contacts saved on the phone. Those can include the developer, who is then sent that day's conversations and jobs. On a company phone, the review screen says so each time. In Medical Compliance, the developer is left out. If there's nobody else, the report can only be shared.

These rules decide which addresses the app fills in. The person sending a report can still change the address in Mail, or share the file with anyone, so check who it's going to before you send it.

## What's new

1. **Transcripts.** Save everything said on a job, or on every job in a day, as a text file.
2. **Support reports.** A transcript with extra detail for troubleshooting: which AI answered, how long it took, which manual pages it used, and whether anything went wrong. Anything that looks like a key or token is masked automatically. Names, addresses and what was said are not.
3. **Send to support after a problem.** When the assistant fails to answer, the app offers to send a report.

Nothing is ever sent on its own. The person always sees the report first and taps Send.

## Where to find it

| To do this | Go here |
|---|---|
| Save one job's transcript | **Job** tab → tap a past job → **Export transcript…** → **Transcript** |
| Send one job to support | **Job** tab → tap a past job → **Export transcript…** → **Support report with troubleshooting details** |
| Send today's conversations so far | **Job** tab → **Send today's conversations…** |
| Send an earlier day | **Job** tab → **Past jobs** → **Export a day…** → pick a day → **Transcript** or **Support report** |
| Send only the last conversation | **Settings** → **Advanced & Support** → **Send Last Conversation** |
| Send today from Settings | **Settings** → **Advanced & Support** → **Send Today's Activity** |
| Send straight after a problem | tap **Send to support** on the **That didn't work** banner |

## The review screen

Every support report opens on a review screen first. It shows:

- what's in the report: usually how many jobs, lines of conversation and AI turns, and how many turns failed;
- what was masked, such as a key or token;
- who it's addressed to, if it has an address;
- the whole file, to scroll through. The email and the shared file are exactly this.

Two buttons send it:

- **Email to Support** opens an email to that address with the report attached. You can add a note before sending.
- **Share the File…** sends it another way, such as Messages or AirDrop.

If the phone's report settings change while the review screen is open, for example because the company's setup changed, the app makes the report again when you tap a button, and asks you to check it before you send it.

For a whole day, a switch lets you include or leave out conversations that weren't part of a job. A report about a day or a job also has recent messages from the app's debug log. A report about one reply or one conversation doesn't.

**Send Last Conversation** sends less: the most recent conversation, the details of each of its AI turns, and what the app recorded from five minutes before it to five minutes after. Nothing else said that day is in the report. Use it when one exchange went wrong and the rest of the day isn't support's business. If that conversation was part of a job, the report says which job, but the job's own log isn't in it — send the job from the **Job** tab for that.

## When something goes wrong

If the assistant can't answer, a banner appears at the top of the screen:

> **That didn't work** — 10:42 — no internet connection. **Send to support**

Tap **Send to support** to open the review screen. It opens on the conversation the failed answer was part of. To send everything from that day instead, choose **The whole day** at the top of the review screen. Tap **×** on the banner to dismiss it; it won't appear again for 10 minutes.

## Reading a report

Each job starts with its job number, the machine, and when it started and finished. Then everything that happened, in time order:

```
09:13  Technician: How do I check the flame sensor?
09:13  · AI turn answered
           manual pages: service manual, page 12
           timing: reply complete after 3.4 s
09:14  Assistant: Turn the power off, then remove the sensor ...
09:30  · AI turn FAILED — offline
```

- **Technician** and **Assistant** lines are the conversation.
- **AI turn** lines show what happened behind the scenes for the line above: which AI answered, which manual pages it used, whether a photo was sent, and how long it took. Recorded web searches include the query and text returned to the AI, with source URLs when available. Long contents are marked **truncated**. These are the search tool's results, not copies of the full web pages. **FAILED** marks a problem.
- At the end there are details about the phone and glasses, for the support team.

## What a report doesn't include

- **Audio recordings.** Reports are text files, so they have no audio in them. The app can save audio recordings, but they aren't added to reports.
- **Full conversations from the live modes** (Gemini Live and OpenAI Realtime). These modes don't save conversations, so use the normal voice mode for the pilot. During a job, unless it's paused, what the technician says is still saved in the job's log, and a transcript or report with that job can include it.

## Report a Problem is different

**Settings** → **Advanced & Support** → **Report a Problem** is for problems with the app itself. It's addressed to the developer of Avenkin, even from a company phone. It has the app and system versions, the phone model, its language and region, the AI provider, the results of any self-tests, and whether glasses are connected, their battery and whether they have a display. A self-test result has only the test's name, whether it passed, how long it took and a fixed reason. The report has no conversations, jobs, documents, debug log or names. **Copy Report** shows you the report before you copy it. For anything about a job or a customer, use **Send to Support**.

**Export Diagnostics** is a list of what the app did, with crash notes and the screens last open. It can include earlier runs of the app, up to 7 days old. It has no conversations, jobs, documents or names, and tools and models somebody named themselves are shown as "custom". It shows the phone's time zone, but not its location. The app doesn't suggest who to send it to.

## Privacy

The app keeps a record of each AI request for up to 14 days, on the phone only, with a storage limit that may remove older records sooner. It includes the AI model, timings, pages used, errors, and limited text from web searches: the queries and what was returned. For rule chains, table lookups and manual lookups, it also includes limited text of what was asked and returned. Book text is left out of table and manual lookup results only. Keys and tokens are masked before search, rule chain and lookup contents are saved and again when a support report is made. Search, rule chain and lookup contents can still contain names, locations or other personal information. The records can be deleted in **Settings** → **Advanced & Support** → **Delete AI Turn Records**. A support report also contains conversations, so it is only made when someone asks for one, and only sent when they send it. Search, rule chain and lookup contents are not included in the separate **Export Diagnostics** event log or **Report a Problem** report.

## Quick test (1 minute)

You need the support email set (see the start of this guide), one finished job on the phone, and Mail set up with an email account.

**Send a job's transcript**

1. **Job** tab → tap a past job → **Export transcript…** → **Support report with troubleshooting details**.
2. Tap **Email to Support**, then **Send**.

**Send it at the end of the day**

1. **Job** tab → **Send today's conversations…**.
2. Tap **Email to Support**, then **Send**.

**Send it when there's a problem**

1. Turn on **Airplane Mode** and ask the assistant a question.
2. When the **That didn't work** banner appears, tap **Send to support**.
3. Turn **Airplane Mode** off, tap **Email to Support**, then **Send**.

If any step doesn't work, send **Today's Activity** and say in the email which step it was.
