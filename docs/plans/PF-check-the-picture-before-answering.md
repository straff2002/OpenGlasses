# Plan PF — Check the Picture Before Answering (no answer from an old or a black picture, and no count or small print the model can't point to)

**Status:** 🚧 P0 + P1 built 2026-12-29 (one PR), headless. A glasses check is owed.
**Related:** Plan [FD](FD-camera-readiness-and-durable-actions.md) (what counts as a current view), Plan
[FF](FF-blind-assistant-readiness.md) (reading, and saying why a capture failed), Plan
[NA](NA-blind-reply-safety-check.md) (checking what a reply claims), Plan
[OD](OD-capture-button-to-talk.md) (talk about what I see).

## Trigger

A model answers from whatever picture it is given. Three kinds of picture lead to a confident wrong
answer the wearer can't check:

1. **One from before the question.** When the glasses don't deliver a photo, the app uses the latest
   video frame, up to ten seconds old. That is long enough to have turned round.
2. **A black one.** A hand, a hat or a dark room, and a model that describes something anyway.
3. **One where the detail isn't there.** Asked how many, or what the small print says, a model gives
   the usual number.

## What it does

- **A frame stands in for a photo only if it arrived after the question,** or in the second before
  it. If none has, the app waits up to 1.5 s for the next one, and otherwise says the photo failed.
- **A black picture is said to be black.** For a turn that is only about the picture ("take a picture",
  the Photo button, talk about what I see) the app says "The picture came out black. Something may be
  covering the camera, or there's no light", and asks no model. On any other turn the model is told
  what the phone measured, so a question that didn't need the picture is still answered.
- **Counts and small text come with their evidence.** Each camera picture goes with a rule: find each
  thing before saying the number, and say where they are; say only the characters that can be made
  out, and what hides the rest. A model on the phone gets one short line.

## Design

- **Black means nothing to see, not dim.** Mean brightness under 5% *and* almost no lit pixel. A lamp
  in a dark room, a street at night or a dim label still goes to the model. The existing "too dark
  to read" measure stays what it is: advice after reading has failed.
- **The frame's own arrival time is used,** not the stall detector's clock, which a pause or a restart
  moves forward without a picture.
- **The evidence rule goes with every camera picture** rather than with questions that look like
  counting. The app answers in 21 languages, and a word list would miss most of them.
- **A photo framed on the phone's screen is not checked for black.** The wearer saw it.

## Limits

- The rule asks the model to look first. It can't prove that it did.
- Live conversations have their own freshness rules (FD) and are not changed here.

## Phases

- **P0** ✅ `PictureCheck`: which frame may stand in, what is black, what the model is told. Tests.
- **P1** ✅ The glasses camera's fallback, the photo turns, the pictured question.
- **P2** On glasses: a hand over the camera; a dark room with one lamp; turn round while a photo is
  failing; count things on a shelf and read a small label, with a cloud model and with one on the
  phone.
