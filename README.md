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

FireVol can also be driven from scripts and automation tools. It listens for the distributed notifications `io.github.florianfreyd.firevol.up`, `.down` and `.mute`. To leave the volume keys to another tool, turn off its own key handling:

```sh
defaults write io.github.florianfreyd.firevol disableKeys -bool true
```

For example, with [Hammerspoon](https://www.hammerspoon.org):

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

This route also helps on Macs whose device management blocks the Accessibility permission for new apps.

Restart it after a settings change with `launchctl kickstart -k gui/$(id -u)/io.github.florianfreyd.firevol`.

## Tip: hiss

FireVol turns the signal down before it reaches the hardware. Any hiss from the interface's output stage or your speakers stays at the level set by their knobs. Set FireVol to 100%, turn the hardware knob down to your loudest normal listening level, and use the keys from there.

## Notes

- Tested on macOS 27 with an RME Fireface UCX II. The audio path and the scripting route are in daily use. The built-in volume keys are new, so please open an issue if they misbehave on your Mac.

- `build.sh` signs ad-hoc unless you have a code signing identity (set `SIGN_ID`). With ad-hoc signing, macOS may ask for the permissions again after a rebuild.
- Logs go to `~/Library/Logs/FireVol.log`, only on start, device changes and audio glitches.

## FAQ

**Why can't I change the volume of my audio interface on a Mac?**
Many pro audio interfaces leave volume to their own hardware knob or mixer software, so macOS gets no volume control and greys out the volume keys. FireVol adds a software volume in front of the interface.

**My RME Fireface volume keys don't work. Does FireVol help?**
Yes. That is the setup FireVol was built and tested on (Fireface UCX II).

**Why can't I control the volume of my HDMI or DisplayPort monitor on a Mac?**
Most monitors give macOS no volume control over HDMI or DisplayPort. FireVol uses the same mechanism for them. This case is untested so far, so feedback is welcome.

**Is FireVol a free alternative to SoundSource?**
For this one job, yes. FireVol only brings back the volume keys for outputs without a volume control. SoundSource does much more (per-app volume, effects, routing).

**Does it change the sound quality?**
At 100% the audio passes through untouched. Below 100% it is scaled in 32-bit float, which you will not hear at normal listening levels.

## License

MIT
