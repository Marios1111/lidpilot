<!-- sparkle-sign-warning:
IMPORTANT: This file was signed by Sparkle. Any modifications to this file requires updating signatures in appcasts that reference this file! This will involve re-running generate_appcast or sign_update.
-->
## 2.0.6

- In-app updates with Sparkle are now the default, even if you installed
  LidPilot with Homebrew. Your existing choice and automatic check
  preference are preserved. You choose when to install.
- Prefer Homebrew? For future upgrades, choose Settings → Updates →
  Homebrew → Copy Command & Quit. Run the command in Terminal and reopen
  LidPilot. Launch at login and your hooks stay in place. LidPilot tries
  to restore a previously enabled helper. macOS may ask for approval.
- Both update paths wait for Agent Tasks and sessions to finish. LidPilot
  checks that the helper is idle before removal and verifies the helper
  on return. A late Sparkle check cannot interrupt an installation.

On 2.0.5 or earlier, choose Sparkle for in-app updates or complete your
current version’s Homebrew cleanup steps before upgrading. Keep the lid
open and wait for Off. Physical lid and power checks were not repeated
for 2.0.6. Agent Tasks remains experimental.

