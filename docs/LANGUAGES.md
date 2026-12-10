# Languages supported for OCR and speech to text

RenameConvert delegates both jobs to Apple frameworks, so the language lists are whatever
models macOS has on the machine you run it on — not a list the app ships. This page records
what was measured on the development Mac (**macOS 27.2.1, 2026-12-10**); your lists may
differ after a macOS update or on a Mac set up in another region.

| Engine | How the language is chosen | Where it runs |
|---|---|---|
| Apple Speech (recording → `.txt`) | One locale per transcription — see below | On-device only; a language without a local model is refused, never uploaded |
| Apple Vision (picture → `+ocr.txt`) | Detected automatically per image | On this Mac, built into macOS |

## Speech to text: 8 languages with an on-device model here

Measured with `RenameConvert --speech languages` (8 of the 62 locales the framework offers):

| Language | Code |
|---|---|
| English (India) | `en-IN` |
| English (United States) | `en-US` |
| English (Indonesia) | `en-ID` |
| English (Philippines) | `en-PH` |
| English (Saudi Arabia) | `en-SA` |
| Hindi (India) | `hi-IN` |
| Hindi, written in Latin letters | `hi-IN-translit` |
| Mandarin Chinese (China) | `zh-CN` |

### Which of these is used?

The recogniser is created for **one** locale before it listens, and there is no per-file
language detection — a Hindi recording listened to as English comes out as English-shaped
garbage. The choice is, in order:

1. The QA pin `RENAMECONVERT_SPEECH_LOCALE` (command line only).
2. **Settings → Tools → Apple Speech → “Transcription language”** — the picker you set
   yourself. It lists only the languages above, plus **Auto**.
3. **Auto**: your Mac's system language when its model is installed (English (India) on the
   Mac this was measured on), otherwise the first installed model for the same language,
   otherwise a refusal that lists what is installed.

So with several languages installed, pick the recording's language in Settings first, then
rename it to `.txt`. Turning on more models happens in System Settings → Keyboard →
Dictation (the model downloads once) — RenameConvert never downloads a speech model itself.

### Per-file language in the filename

For a single recording, put the language in its name instead of changing Settings:

```bash
lecture+hindi.txt      # listen in Hindi
meeting+english.txt    # listen in English (India here)
voice+hi-in.txt        # by full code — hi-in, en-us, zh-cn all work
note+hi.txt            # by bare language — hi, en, zh
```

The modifier only applies when a recording (or a video's soundtrack) becomes text.
A language with no installed model is refused by name, listing the installed languages
above, and nothing is changed. It works with `+keep` and `+transcribe` as well.
Priority when several are given: QA pin (`RENAMECONVERT_SPEECH_LOCALE`) → filename
modifier → Settings picker → Auto.

## OCR: 33 languages detected automatically here

Measured from Vision's `supportedRecognitionLanguages()` on the same Mac. `scan+ocr.txt`
needs no language setting — detection is automatic per image, with language correction on.

| Language | Code |
|---|---|
| Arabic (Saudi Arabia) | `ar-SA` |
| Arabic (Najd variant, as reported by Apple) | `ars-SA` |
| Czech | `cs-CZ` |
| Danish | `da-DK` |
| German | `de-DE` |
| English (United States) | `en-US` |
| Spanish (Spain) | `es-ES` |
| Finnish | `fi-FI` |
| French | `fr-FR` |
| Hindi (India) | `hi-IN` |
| Indonesian | `id-ID` |
| Italian | `it-IT` |
| Japanese | `ja-JP` |
| Korean | `ko-KR` |
| Marathi (India) | `mr-IN` |
| Malay (Malaysia) | `ms-MY` |
| Norwegian Bokmål | `nb-NO` |
| Dutch | `nl-NL` |
| Norwegian Nynorsk | `nn-NO` |
| Norwegian | `no-NO` |
| Polish | `pl-PL` |
| Portuguese (Brazil) | `pt-BR` |
| Romanian | `ro-RO` |
| Russian | `ru-RU` |
| Swedish | `sv-SE` |
| Thai | `th-TH` |
| Turkish | `tr-TR` |
| Ukrainian | `uk-UA` |
| Vietnamese (as reported by Apple) | `vi-VT` |
| Cantonese (Simplified characters) | `yue-Hans` |
| Cantonese (Traditional characters) | `yue-Hant` |
| Chinese (Simplified) | `zh-Hans` |
| Chinese (Traditional) | `zh-Hant` |

English OCR uses the `en-US` model (there is no `en-IN` variant); English text works either
way. Detection is per image, so a page that mixes scripts may have parts missed.

## Gujarati

**Gujarati is in neither list above** on this Mac — there is no on-device Gujarati speech
model installed, and Vision does not offer Gujarati OCR. Gujarati recordings and Gujarati
text in pictures will not convert correctly until Apple ships those models in a macOS
release this Mac receives. Hindi and Marathi (Devanagari) work in both engines.

## Checking your own Mac

```bash
# Speech: which on-device models are installed, and which language would be used
/Applications/RenameConvert.app/Contents/MacOS/RenameConvert --speech languages

# OCR has no equivalent app command; its list comes from the Vision framework
# and changes only with macOS updates.
```
