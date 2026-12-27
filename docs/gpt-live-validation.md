# GPT-Live conversations: first run (tester checklist)

For whoever has an OpenAI API key with GPT-Live access, a pair of Meta glasses and a build of the app
with the glasses features (not the phone-only store build). Nothing here has been run yet: not against
OpenAI, not on glasses. Every step is owed, and the first person through it is the first to hear
whether it works. The plan is `docs/plans/OQ-gpt-live-connection.md`.

Work through the steps in order: each one depends on the one before. When a step does not give the
expected result, stop there and send back what it asks for. The screen and control names below were
read from the code, not from a running app; if one is worded differently, say what it said.

**What it costs.** OpenAI bills GPT-Live by the minute to the key's account: about 5 US cents a
minute, 7 with the camera on. Lookups and tools are billed on top. The whole checklist is about 20
minutes of conversation, so about 1.50 US dollars. Step 2 alone is about one cent.

**What never to send back:** the API key, and anything said in a conversation that is private. Figures,
yes or no answers and the exact words of a message the app showed are what help.

**Where things are.** The switch: Settings › Assistant, at the bottom under **Experimental**,
**OpenAI GPT-Live models**, on unless you turned it off. The models: Settings › Assistant › **Live conversation** › **Realtime
Models**. The check and the last session's figures: Settings › Advanced & Support › **Advanced** ›
**Developer** › **GPT-Live**. Simple Mode hides the Experimental sections, so turn it off first.

## 0. Before you start

- Connect the glasses and allow camera access in Meta AI. Check **Audio-Only Mode** is off.
- Note the iPhone model, the iOS version, the glasses model, and the app's build number.
- Be somewhere you can talk aloud, on Wi-Fi for the first pass.

**Send back:** those four facts.

## 1. The switch and the model

Turn on **OpenAI GPT-Live models**. Then **Realtime Models** › **Add Realtime Model**: leave
**Provider** on OpenAI, set **Protocol** to **OpenAI GPT-Live** (the **Model ID** becomes
`gpt-live-1.2`), paste the key into **API key**, leave **Lookup model** empty, and **Save**.

**Expected:** the protocol is offered only with the switch on. The form shows the cost lines.

**Send back:** whether the protocol appeared, and whether the model saved.

## 2. The connection, with no microphone and no camera

In **Developer** › **GPT-Live**, tap **Check the GPT-Live connection**. If the app asks whether it
may send data to OpenAI, allow it.

**Expected:** **Result** says "Connected and closed", **Session started** says Yes, **Camera video**
says Accepted, and **Final usage** shows a few seconds.

**Send back:** every row as shown. This one step tells us whether the key is accepted from a phone,
whether OpenAI took our video section, and whether the session starts and closes cleanly. If
**Result** is a message instead, its exact words. "This OpenAI key can't use GPT-Live." means the key
has no access yet, and nothing below can be tried with it.

## 3. A voice conversation

On the main screen open the **Model** tile, set **Mode** to **Realtime**, and choose the new model.
Start a live conversation the way you usually do. Allow the microphone if asked. Say hello and ask
two or three ordinary questions. Talk over it once while it is answering.

**Expected:** you hear the model through the glasses and it hears you through the glasses'
microphone. It stops when you talk over it. The app's ready cue, "Ready. I'm listening.", is only
given while **Blind Assistant** or one of the presets in step 7 is selected.

**Send back:** whether you heard it and where the sound came from (glasses or phone); whether it
heard you; whether it stopped when talked over; how long after you finished speaking it began to
answer; anything that sounded wrong (echo, its own voice fed back, silence).

Audio is the part most likely to need a fix. If you hear nothing, or it never hears you, stop here.

## 4. What it sees

With the camera on, look at something plain and ask what is in view. Turn your head to something
else and ask again. Ask it to read a large sign or a book cover.

**Expected:** it answers from what the glasses see now, and the second answer follows the turn of
the head.

**Send back:** whether both answers matched what was in front of you; whether large text was read
correctly. If it says it has no view, or you hear "This conversation has no camera view.", say so.
After stopping the session, **Developer** › **GPT-Live**: the **Last session**, **Camera video**,
**Frames sent**, **Video time** and **Final usage** rows.

## 5. The camera off and on, and a held frame

During a conversation turn the camera off with the camera control, ask what is in view, turn it on
again and ask once more. If you use frame pinning, hold a frame, ask about it, release it and ask
again.

**Expected:** with the camera off it says it has no live view and does not describe what it saw
earlier as if it were now. It does not announce the change by itself.

**Send back:** what it said at each of the four moments, in a few words.

## 6. Mute, a tool, and ending

Mute the microphone, speak, unmute. Ask for something that needs a tool, such as the weather or a
timer. End the conversation by voice, then start one and end it with **Stop Session**.

**Expected:** muted speech is not answered. The tool's result is spoken, usually after a short
"let me check". Both ways of ending work.

**Send back:** yes or no for each, and how long the tool answer took. A first tool call that fails
with a message about the lookup model means the key cannot use the default lookup model; say what
the message was.

## 7. The watch presets

With the GPT-Live model chosen, Settings › Assistant › **Live conversation** › **Live preset** lists
four more: **Observation**, **Audio Description**, **Find Something** and **Silent**. The row is
there only while the switch is on and the chosen live model takes video. Try each for two or three
minutes, indoors, somewhere safe to walk slowly.

- **Observation.** Say nothing and move about a room, toward a door, past a chair, to some stairs.
- **Audio Description.** Have someone do something in view: wave, pour a drink, walk across.
- **Find Something.** Name an ordinary object in the room, then look around until it is in view.
- **Silent.** Say nothing for a minute, then ask a question.

**Expected:** Observation and Audio Description speak without being asked, briefly, and stay quiet
while nothing changes. Find Something says when the thing is in view and where. Silent says nothing
until you speak. None of them names a person, says who someone might be, or guesses an age or a
feeling; asked to find a particular person, Find Something says it can't identify people.

**Send back:** for each preset: did it speak unasked (yes or no), was it too quiet, about right or
too talkative, and one example of something useful and one of something wrong or missed. Whether it
ever said a way was clear or safe. Whether it ever identified or guessed at a person. This is the
step we know least about: OpenAI documents it as something the prompt asks for, and nobody has
heard it yet.

Do not rely on any of these for getting around. They are being tried, not trusted.

## 8. Blind Assistant on this model

Choose **Blind Assistant** as the live preset and hold a short conversation about what is in view.

**Expected:** it behaves as Blind Assistant does on the other live models. If the app's reply check
stops an answer, the model's voice cuts off at once and the app's own line is heard in full; the
model is heard again on the next question.

**Send back:** whether that check fired, and if it did, whether the voice cut off at once or
finished its sentence first.

## 9. The phone locked

Start a conversation with the camera on, lock the phone, put it in a pocket, and after a minute ask
what is in view. Do it once with **Blur Bystander Faces** off and once with it on.

**Expected:** audio carries on either way. With the blur off, it should still see. With the blur
on, the app sends no picture from a locked phone: you should hear once "The camera view is paused
while the phone is locked.", and the model should say it has no live view.

**Send back:** for each of the two runs: did audio carry on, did it still see, and what you heard.

## 10. Losing the connection

During a conversation, turn Wi-Fi off so the phone moves to mobile data (or walk out of Wi-Fi
range).

**Expected:** it comes back within several seconds, and it still knows what you were talking about.
With **Blind Assistant** or one of the presets in step 7 selected you also hear "Connection lost.
Trying to get it back.", then "Back. I'm listening."; with any other preset the app gives no cue.
It has no picture from before the break until it looks again.

**Send back:** what you heard, how long it took, and whether it remembered the conversation.

## 11. A long session

Leave a conversation running with the camera on for 20 minutes or until it ends, talking now and
then.

**Send back:** how long it ran and how it ended (your stop, a spoken warning then an end, or "Voice
session lost. I couldn't reconnect.", which is "Connection lost. I couldn't get it back." with the
presets named in step 10); how warm the glasses felt; the glasses' battery before and after; and the
**Last session** rows afterwards, so the estimated cost can be compared with OpenAI's bill. When
OpenAI's time runs out the app tries to start a new session by itself, and the rows are for the last
one only.
