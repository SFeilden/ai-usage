# AI Usage

See how much of your weekly AI allowance is left without opening a dashboard. Choose one or more subscriptions in the Mac menu bar, then add a desktop widget for each one.

![Synthetic menu bar labels and widgets showing three different spending paces](docs/preview.png)

*SwiftUI preview with fictional data. Green means more than five percentage points to spare, gray means within five points of an even pace, and red means more than five points over. Pace compares the allowance left with time left in the week.*

## Install with an AI assistant

Copy this repository’s URL into a coding assistant that can work on your Mac, then paste the following request. Replace **PROVIDER** with your subscription.

> Install AI Usage from the GitHub link above for PROVIDER only. Read the README and review the install scripts before running them. Check macOS, Xcode, local signing and provider compatibility first. Build locally and preserve my other apps and settings. Leave sign-in and consent to me. Never ask me to paste credentials into chat. Help me add the widget, compare it with the provider’s usage screen and check the next automatic refresh. Tell me what you could verify.

## Compatibility

Apple Silicon Mac, macOS 26 or later, full Xcode 26 or later with first launch complete, and a local Apple Development signing identity for both targets. The app is distributed as source. The person building it supplies their own team ID. Check with your administrator before installing on a managed Mac.

| Select | Usage source | What to expect |
| --- | --- | --- |
| Codex | ChatGPT or Codex Mac app in Applications with a signed-in Codex account | Weekly Codex quota and optional credits. Other ChatGPT message caps are separate. |
| Gemini | [Antigravity CLI](https://antigravity.google/docs/cli/commands/usage/) signed in to your Google account | Gemini weekly and optional five-hour quotas for Antigravity. |
| Grok | Grok CLI signed in to a personal account | Experimental. Requires the weekly unified billing meter. Other billing periods are rejected. |
| Claude | [Claude Code status line](https://code.claude.com/docs/en/statusline) | Activity-based weekly and optional five-hour data. Requires the setup below. |
| Custom | Your own local data adapter | A weekly percentage and reset time for another subscription. |

The app checks for the **agy** and **grok** executables in ~/.local/bin, /opt/homebrew/bin and /usr/local/bin, then legacy application support locations. Install vendor tools from their official sources separately. Use the same account in the CLI and dashboard. A web subscription alone may not provide a compatible meter.

## Build and install

1. Clone this repository or download and extract the GitHub source ZIP. Open Terminal in its root folder.
2. In Xcode → Settings → Accounts, choose your team and make sure you have an Apple Development certificate. Find your ten-character Team ID in your Apple developer membership details.
3. Run the following with your own team ID. If using a ZIP without executable permissions, first run `chmod +x scripts/*.sh`.

```sh
TEAM_ID=YOURTEAMID ./scripts/install.sh
```

The installer tests the package, builds and verifies the signed app, copies it into **~/Applications** and opens it. Add **AI Usage** to Login Items in System Settings if you want it to start at login. To check the signed build without installing, append `--check`.

4. Choose a provider in **AI Usage** in the menu bar. Click a usage percentage to refresh, view details or enable additional subscriptions. Each provider follows one active account.
5. Right-click the desktop → **Edit Widgets** → **AI Usage**. Add a small or medium widget. Right-click it → **Edit Widget** and select the same provider. Repeat for each subscription.
6. Compare the weekly percentage and reset with the same provider’s dashboard. Leave the app running for 15–16 minutes and check that the reading time advances without clicking Refresh. macOS controls when widgets redraw. Imported feeds need a new observation before their timestamps advance.

### Claude and custom feeds

From the checkout run `swift build -c release --product usage-check`. Keep that checkout in place. Run `swift build -c release --show-bin-path` to locate the executable.

**Claude** — Configure Claude Code’s statusLine command with the absolute executable path followed by `claude`. Quote the path if it contains spaces. Merge this example into Claude Code settings only if you have no status line configured. If you already have one, keep it and pass the same JSON input to both commands from your own wrapper.

```json
{
  "statusLine": {
    "type": "command",
    "command": "\"/absolute/path/to/usage-check\" claude"
  }
}
```

Claude Code sends status JSON on standard input. The helper keeps only quota fields and the receipt time. It cannot independently poll Claude. A session without a seven-day limit produces no reading. The receipt time reflects the status event, which may reuse provider data.

**Custom** — Feed a fresh observation to `usage-check custom` on standard input from a trusted integration. Use Unix seconds and the original observation time. Example format with fictional timestamps.

```json
{"remainingPercent":64,"resetsAt":1900604800,"observedAt":1900000000}
```

The app reads the latest local file every 15 minutes. Future observations and out-of-range percentages are rejected. A custom feed needs its own data source. See [Contributing](CONTRIBUTING.md) to add a built-in reader.

## Privacy and troubleshooting

- The host runs local provider tools outside the app sandbox. Those tools communicate with their vendors using their own sign-in. AI Usage makes no model requests, runs no analytics service and does not read browser storage or credential files. Only enable tools you trust.
- The sandboxed widget reads quota snapshots in the locally signed App Group. Menu bar percentages, desktop widgets and credit details may be visible during screen sharing.
- The app checks every 15 minutes while running and catches up after wake. A transient failure may retain the last value. After 30 minutes the card shows **Update delayed**. At the weekly boundary the percentage disappears until a new reading arrives. Sign-in errors clear the displayed quota.
- If the widget is blank, open the installed app, enable the provider and verify both targets use the same signing team. Check CLI sign-in and supported quota windows if usage is unavailable.
- Before switching accounts, disable the provider and stop any associated feed. Sign in with the vendor, then enable the provider again. To remove the app, disable all subscriptions, remove any configured status command, quit and move the app to Trash. Remove the checkout and any residual AI Usage feed files in ~/Library/Application Support/AI Usage if no longer needed.
- For upgrades, quit and move the previous app to a backup location, then rerun the installer with the same team. The installer refuses to overwrite an existing app.

## License

[MIT](LICENSE). Independent project. Provider applications, tools and trademarks belong to their respective owners. No provider binaries are included.
