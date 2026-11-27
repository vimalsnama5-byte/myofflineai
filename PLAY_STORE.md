# Publishing Packet AI on Google Play

A step-by-step checklist. The code-side requirements are already done:

- [x] No "All files access" permission. Models are stored in the app's private storage.
- [x] "Report response" button on every AI reply, as required by Play's
      [AI-generated content policy](https://support.google.com/googleplay/android-developer/answer/13985936).
- [x] Release signing reads `android/key.properties`.
- [x] Privacy policy: [`PRIVACY_POLICY.md`](PRIVACY_POLICY.md).
- [x] Application ID set to `com.vimal.packetai`.
- [x] New launcher icon (adaptive + Android 13 themed icon).
- [x] Store icon (512×512), feature graphic (1024×500) and 6 phone
      screenshots (1080×1920) in [`store/`](store/). The HTML/SVG sources
      are in `store/src/` if you want to edit the text and re-render them.
- [x] Removed the Xbot avatar (Mixamo licence). Added the "Built with Llama"
      notice to the Llama 3.2 model.

---

## 1. Create the Play Console account (one time)

1. Go to <https://play.google.com/console/signup> and pay the one-time **US$25** fee.
2. Complete **identity verification**. You need a government ID, and the name
   must match your payment profile.
3. **New personal accounts must run a closed test first.** At least **12 testers**
   have to stay opted in for **14 days in a row** before you can apply for
   production. Start this as early as possible (see step 6).

## 2. Application ID (permanent!)

The ID is **`com.vimal.packetai`**. It can never change after the first
upload. Because the ID changed, uninstall any older test build before
installing the new one: Android treats it as a different app.

## 3. Create your upload key (one time, on your PC)

In a terminal (Windows: Command Prompt):

```bash
keytool -genkey -v -keystore %USERPROFILE%\upload-keystore.jks -storetype JKS -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

(macOS/Linux: use `~/upload-keystore.jks`.) `keytool` comes with Android
Studio's JDK, for example `"C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe"`.

Then create **`android/key.properties`**. Git already ignores it, so **never commit it**:

```properties
storePassword=YOUR_STORE_PASSWORD
keyPassword=YOUR_KEY_PASSWORD
keyAlias=upload
storeFile=C:/Users/YOUR_NAME/upload-keystore.jks
```

Use forward slashes in `storeFile`. **Back up the .jks file and passwords
somewhere safe.** With Play App Signing, Google can reset a lost upload key,
but it takes days.

## 4. Build the app bundle

```bash
flutter clean
```

```bash
flutter build appbundle --release
```

Output: `build/app/outputs/bundle/release/app-release.aab`

For every new upload, raise the build number in `pubspec.yaml`, for example
`version: 1.0.1+2`. The number after `+` must always increase.

## 5. Create the app in Play Console

**Create app** → name `Packet AI`, default language English (or English
India), App, Free.

### Store listing

- **App name** (max 30): `Packet AI – Offline Assistant`
- **Short description** (max 80):
  `Private AI assistant that runs fully offline. Chat, voice, notes & documents.`
- **Full description**: see the text at the end of this file.
- **App icon**: `store/icon-512.png`
- **Feature graphic**: `store/feature-graphic-1024x500.png`
- **Phone screenshots**: upload `store/phone-screenshot-1.png` … `-6.png`
  in order. Talking avatar → Indian languages → offline & private →
  memory → documents → voice notes. You can add 1–2 real captures from
  your phone too (Play allows up to 8).
- **Category**: Productivity. **Contact email**: your support email. It must
  match `AppInfo.supportEmail` in `lib/services/app_info.dart`, which receives
  the in-app reports.

### Privacy policy URL (required, because the app uses the microphone)

Play needs a **public web link**. Easiest options:

- Make a free page on **Google Sites** and paste in `PRIVACY_POLICY.md`, or
- Enable **GitHub Pages** for a public repo and link the file.

### App content (Policy → App content)

| Section | Answer |
|---|---|
| Privacy policy | The URL above |
| Ads | **No ads** |
| App access | All functionality available without special access (no login) |
| Content rating | Fill in the IARC questionnaire honestly. Category: *Utility/Productivity*. Say **yes** when asked whether users can interact with or see AI-generated content. |
| Target audience | **18 and over** (recommended). Picking children's ages pulls in the much stricter Families policy. |
| News app | No |
| Data safety | See below |
| Government apps | **No** |
| Financial features | **"My app doesn't provide any financial features"** |
| Health apps | **Tick nothing.** Choose that the app has no health features |
| App category | **Productivity**. Not Health & Fitness, Medical or Finance |

> ⚠️ **Personal developer accounts can't publish health, financial, VPN or
> government apps.** If any of the declarations above says otherwise, Play
> rejects the app with *"Violation of Play Console Requirements … requires
> an organization account"*. Fix the declaration and send the changes for
> review again.

### Data safety form

- **Does your app collect or share any of the required user data types?** → **No**.
  Everything (chats, audio, notes, documents) is processed and stored only on
  the device. Data that never leaves the device does not count as "collected".
- **Is all user data encrypted in transit?** → Yes. Model downloads use HTTPS.
- **Can users request their data be deleted?** → Data stays on the device. Users
  can delete it in the app or by uninstalling.

Reports go out only when the user sends an email from their own mail app, so
the app itself doesn't transmit them.

**Built-in phone voice:** with this setting on (the default), speech is
recognised by Android's system speech service, which may use Google's servers
when the phone has no offline pack for the language. The app itself does not
collect or transmit audio, so the answer above stays "No". Keep the privacy
policy's microphone section (which explains this) published at your policy URL,
and re-publish it after this update.

## 6. Testing tracks

1. **Internal testing** (instant, up to 100 testers): upload `app-release.aab`,
   add your own email, and install from the opt-in link. Test the release
   build: model download, chat, voice, avatar, and the Report button.
2. **Closed testing** (required for new personal accounts): create a track,
   add at least **12 testers** (friends or family Google accounts, or a Google
   Group), share the opt-in link, and keep them opted in for **14 days**.
3. Then **Dashboard → Apply for production access**, answer the questions
   about your testing, and roll out to **Production**.

Google's review takes from a few hours to about 7 days.

## 7. Things to double-check before production

- **Voices on the test phones.** Replies in Indian languages use the phone's
  own voices (Google Speech Services) unless a downloaded voice matches the
  language. If a language has no voice, the app shows a warning in
  Settings → **Install Indian language voices**, which opens Android's
  *Install voice data* screen. Test on at least one phone where you
  haven't installed extra voices.

- **16 KB memory pages.** Since Nov 2025, Play requires native libraries to be
  16 KB-aligned. sherpa-onnx (speech) is already 16 KB-aligned, and Thermion
  (3D) says it supports 16 KB. llamadart and pdfrx download their native
  libraries at build time, so check after uploading: **App bundle explorer**
  shows a warning if any library isn't compliant. Locally, Android Studio →
  *Build → Analyze APK* also flags it.
- **Model licenses.** The app downloads third-party models at runtime:
  - Llama 3.2 needs the "Built with Llama" notice and acceptance of Meta's
    license. Consider adding that to the model's description in setup.
  - Qwen 2.5, SmolLM2 and Whisper are permissive (Apache 2.0 / MIT).
  - Piper voices vary by voice. Check each voice's model card.
  - Avatars: the 2D avatar is drawn by the app, and Maya is CC0. The Robot is
    CC0 (three.js example), and the VRM girl is a pixiv sample under the VRM
    sample licence. Xbot has been removed.
- **Test the release build on a real phone.** Release builds shrink code with
  R8. If something works in debug but crashes in release, check `adb logcat`.

---

## Full description (copy into Play Console)

```
Packet AI is a private personal assistant that runs completely on your phone.
No cloud, no account, no tracking — your conversations never leave your device.

★ Chat with an on-device AI
Ask questions, draft messages, summarise ideas and get help with everyday tasks —
even in airplane mode, once the AI model is downloaded.

★ Talk to it — and it talks back
Speak naturally — AI4Bharat IndicConformer understands Indian languages on your
device — and hear replies in a natural voice. A friendly animated avatar
lip-syncs as it speaks.

★ Made for India
Chat and speak in English, Hindi, Tamil, Telugu, Kannada, Malayalam, Marathi,
Bengali, Gujarati, Punjabi and Urdu. Dates and reminders follow Indian
Standard Time.

★ Remembers what matters
Say "Remember my bike service is on Friday" and Packet AI keeps it in its local
memory. Ask "what did I save today?" any time.

★ Notes, voice notes & tasks
Record voice notes, turn chats into clean notes, extract to-do lists and get a
daily summary.

★ Ask your documents
Import PDF, Word, text and Markdown files and ask questions about them — all
processed on your device.

★ Private by design
• Works offline after a one-time model download
• No sign-up, no ads, no analytics
• Your data is stored only on your phone and removed when you uninstall

Note: AI answers can be inaccurate. Use the "Report response" button on any
reply to tell us about harmful or wrong output.
```
