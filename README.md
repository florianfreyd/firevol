<p align="center"><img src="assets/icon.png" width="160" alt="FireVol icon"></p>

# FireVol

Mac volume keys for audio outputs that have no volume control.

Some outputs give macOS no volume control: RME Fireface and other pro audio interfaces (often when running without their own driver), and most HDMI and DisplayPort monitors. On these, the volume keys show a crossed-out speaker and do nothing.

FireVol fixes that with one small app of about 400 lines of Swift. It needs no extra audio driver, no menu bar icon and no subscription.

## What it does

- Volume up, down and mute keys work again, with an on-screen level display.
- Shift + Option + volume key changes the level in fine steps.
- It switches itself on only while such an output is selected. Switch to AirPods or the MacBook speakers and macOS handles the volume as usual.
- At 100% the audio passes through untouched. Below 100% it is turned down in 32-bit float, in 3 dB steps.
- It follows device changes, sample rate changes and sleep on its own.

## How it works

FireVol uses the Core Audio process tap API that Apple added in macOS 14.2.

1. It taps the output device's own stream, unmixed, and mutes the original while tapped.
2. It plays the tapped audio back to the same device through a private aggregate device, so both share one clock and nothing is resampled.
3. It applies the gain with a short ramp, so volume changes make no clicks.

If FireVol quits or crashes, macOS removes the tap at once and audio plays normally again. The worst case is losing the volume keys, never the sound.

## Install

Requires macOS 14.2 or later and the Xcode command line tools (`xcode-select --install`).

```sh
git clone https://github.com/florianfreyd/firevol.git
cd firevol
./install.sh
```

This builds the app into `~/Applications` and starts it at every login. On first run, allow two permissions:

| Permission | Where | Why |
| --- | --- | --- |
| System Audio Recording | Privacy & Security > Screen & System Audio Recording | To tap the output audio |
| Accessibility (called Device Control and Data Access on newer macOS) | Privacy & Security | To catch the volume keys |

Remove it with `./uninstall.sh`.

## Settings

By default FireVol controls every output that has no volume control. To limit it to one device, set part of its name:

```sh
defaults write io.github.florianfreyd.firevol deviceMatch "Fireface"
```

To handle the keys yourself, for example from Hammerspoon, turn off its key handling and send it distributed notifications named `io.github.florianfreyd.firevol.up`, `.down` and `.mute`:

```sh
defaults write io.github.florianfreyd.firevol disableKeys -bool true
```

If macOS will not add FireVol to the Accessibility list, use this route. A Hammerspoon example:

```lua
local ID = "io.github.florianfreyd.firevol"
local KEYS = { SOUND_UP = "up", SOUND_DOWN = "down", MUTE = "mute" }
volumeKeys = hs.eventtap.new({ hs.eventtap.event.types.systemDefined }, function(ev)
  local k = ev:systemKey()
  local action = k and KEYS[k.key]
  local dev = hs.audiodevice.defaultOutputDevice()
  -- only for outputs without a volume control, while FireVol runs
  if not action or not dev or dev:volume() ~= nil or hs.application.get(ID) == nil then return false end
  if k.down then hs.distributednotifications.post(ID .. "." .. action, nil, nil) end
  return true
end):start()
```

Restart it after a settings change with `launchctl kickstart -k gui/$(id -u)/io.github.florianfreyd.firevol`.

## Tip: hiss

FireVol turns the signal down before it reaches the hardware. Any hiss from the interface's output stage or your speakers stays at the level set by their knobs. Set FireVol to 100%, turn the hardware knob down to your loudest normal listening level, and use the keys from there.

## Notes

- The app is ad-hoc signed. After a rebuild, macOS may ask for the permissions again.
- Logs go to `~/Library/Logs/FireVol.log`, only on start, device changes and audio glitches.

## License

MIT
