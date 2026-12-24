# Testing Glance

Thanks for trying Glance. It is one app, Glance Studio: a terminal with Glance built in, which also docks Glance over your other terminals.

## Install

1. Download the DMG: https://github.com/gobinda168/glance-studio/releases/download/feed-terminal/Glance-Studio.dmg
2. Open it and **drag the app to Applications**. Run it from Applications, not from the DMG or Downloads, or it can't update itself.
3. The first time, macOS says the app was downloaded from the Internet and asks if you want to open it. Click **Open**.
4. Allow Accessibility and Microphone when asked; Glance uses them to dock to your terminal and for hold-fn dictation.
5. **One app, two switches.** Glance Studio now includes the overlay. Settings → APP has **Built-in terminal** and **Overlay on other terminals**, both on by default. Turn the terminal off to run Glance as a menu-bar app only (like Glance.app); turn the overlay off to keep it to its own terminal.

## Updates

New builds arrive on their own. Glance Studio checks every hour and shows **New update available** at the bottom left of its window. **Install Now** downloads the update, then **Restart Now** finishes it. The restart ends whatever is running in your terminals, so it waits for you. **Later** hides that build for a day; if it's already downloaded, it installs the next time you quit. You can also choose Check for Updates… from the app's menu any time.

**Updating from 0.1.0-beta.18 or earlier:** newer builds are signed with an Apple Developer ID, so macOS treats the app as new once. Allow Accessibility and Microphone again (if Glance Studio is already on in the Accessibility list but doesn't dock, remove it with **−** and add it back), and choose **Always Allow** if macOS asks about the Keychain. Your settings, keys and secrets stay.

## Coming from Glance.app

Glance.app is retired: Glance Studio does everything it did (turn off **Built-in terminal** in Settings → APP for a menu-bar-only app). Install Glance Studio once and delete Glance.app; its settings and API keys carry over. Glance.app gets no more updates, and while it runs it holds the port Glance Studio's overlay needs, so quit it first.

## Reporting a problem

Run `"/Applications/Glance Studio.app/Contents/MacOS/glance" version` (or use About in Glance Studio) and include the version and commit it prints.
