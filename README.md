# Docket Pad

A handwriting notebook for iPad and iPhone that closes the loop with Flow. Write with Apple Pencil, tick off what you wrote, and send tasks to Flow without copying them out of a notepad.

Native SwiftUI app (iOS 17+), built on PencilKit. A PossAbilities app, built for Ryan's own use.

## What it does

- **Books and pages:** books on shelves, as many pages as you like, each with its own layout: blank, lined, dots, squared, Cornell, meeting minutes (with a carbon strip for actions) or to-do list. Every page gets a red sheet number.
- **Writing:** Apple's full pen set (pen, fountain pen, marker/highlighter, pencil, monoline, watercolour, crayon, eraser, lasso, ruler) from the tool palette.
- **Pen only:** with *Only Apple Pencil writes* on (the default on iPad), a resting hand or finger is ignored and fingers scroll instead.
- **Find tasks:** reads the handwriting on a page on the device (Apple's Vision text recognition; nothing leaves the iPad). Lines starting with a drawn box, or carrying `#flow`, `#task` or "todo", are ticked for you; untick or tick any line before adding.
- **Today:** every task you wrote down that still needs a decision: *Done*, *Tomorrow* (back on tomorrow's list) or *Send to Flow*. A sent task keeps a yellow carbon copy strip for the rest of the day.
- **Morning check-in:** optional weekday notification at the time you pick, saying how many tasks still need a decision.
- **Send to Flow:** posts each task as JSON over HTTPS to the address in Settings, with an optional bearer token kept in the Keychain.
- **Add from photo:** scan a paper note (Apple's document scanner) or pick a photo. The writing is read on the device, you check and fix the text, then it's written onto the page as real PencilKit ink in a handwriting style (Casual, Joined-up or Neat print). It starts below anything already on the page and runs onto new pages if needed. Boxed lines can go straight to Today.
- **Meetings:** record a meeting (keeps going with the iPad locked). It's transcribed on the device (iOS 26's SpeechAnalyzer, or on-device dictation on older versions), then Apple Intelligence's on-device model writes a title, summary and action points. Without Apple Intelligence a basic rule-based summary is used. *File in a book* makes a meeting minutes page with the summary handwritten at the top and the ticked actions in the carbon strip, and adds those actions to Today.

Handwriting styles are single-line fonts: EMS Tech and EMS Readability (SIL Open Font Licence) and Hershey Script (Hershey Fonts licence); see `DocketPad/Resources/Handwriting/Handwriting-OFL.txt`. Not yet: writing in *your own* handwriting, and naming who spoke in a meeting.

Not yet: meeting recording and speakers, two-way sync with Flow, exports, search, and the Android version.

## Flow address

Send to Flow posts this to the address in Settings:

```json
{
  "title": "Change homepage banner",
  "source": "Docket Pad",
  "notebook": "Website fixes",
  "sheetNumber": 412,
  "pageID": "…",
  "taskID": "…",
  "writtenAt": "2026-12-03T09:12:00Z"
}
```

Point it at an n8n webhook, or a Supabase Edge Function that inserts into Flow's tasks table. Any 2xx response counts as sent. Only `https://` addresses are accepted.

## Getting it on your iPad (TestFlight)

1. **App Store Connect → Apps → +** to create **Docket Pad** with bundle ID `uk.org.possabilities.docketpad` (register the ID first under Certificates, Identifiers & Profiles if it isn't offered).
2. Add these repo secrets (the PossAbilities Apple Developer account, same values as Cue and Digital Hub):
   - `APP_STORE_CONNECT_KEY_ID`
   - `APP_STORE_CONNECT_ISSUER_ID`
   - `APP_STORE_CONNECT_KEY_P8`: the full text of the `.p8` file
   - `APPLE_TEAM_ID`
3. Merge to `main`. TestFlight runs, uploads the build, and it appears in the TestFlight app about 10–20 minutes later.

To build locally: `brew install xcodegen && xcodegen generate && open DocketPad.xcodeproj`, then pick your team under Signing.

## Project layout

```
project.yml              XcodeGen spec (generates DocketPad.xcodeproj)
DocketPad/App            App entry and brand
DocketPad/Models         Books, pages, tasks
DocketPad/Stores         Library storage (Documents, file protection on)
DocketPad/Services       Paper, handwriting reading, task detection, Flow, check-in
DocketPad/Views          Today, Books, page editor, Settings
DocketPadTests           Task detection and library tests
.github/workflows        build.yml (every PR) and testflight.yml (main → TestFlight)
```

Archivo Narrow is bundled under the SIL Open Font Licence (`DocketPad/Resources/Fonts/ArchivoNarrow-OFL.txt`).
