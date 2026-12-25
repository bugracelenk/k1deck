# K1 Pro hardware test

2026-12-25, USB `5548:1025`, firmware `V3.010.03.021`, StreamDock closed, probe run as its own app.

## 1. Opening the keyboard

Works without seizing it. Needs Input Monitoring. The HID manager must be opened before it is activated, or IOKit aborts the process.

## 2. Images

- 64x64 JPEG turned 90 degrees clockwise is upright.
- Image slots use the same numbers as the key codes: `5 3 1` on top, `6 4 2` below.
- The keyboard drops the last byte of a full 1025-byte packet, which damaged every image that crossed a packet. With 1023 image bytes per packet all six images are clean.

## 3. Keys and knobs

All as documented. Keys send state 1 on press and 0 on release. Knobs from left to right:

| Knob | Left | Right (clockwise) | Press |
|---|---|---|---|
| 1 | `50` | `51` | `25` |
| 2 | `60` | `61` | `30` |
| 3 | `90` | `91` | `31` |

Turns have state 0, one report per click.

## 4. Animation, six keys, 30 seconds each

| Rate | CPU, share of one core | How it looked to the user |
|---|---|---|
| 30 fps | 5.45% | smooth |
| 20 fps | 3.19% | choppy |
| 12 fps | 2.03% | worst |

A profile at 30 fps shows almost all of the time inside `IOHIDDeviceSetReport` in the kernel, so the cost follows the number of packets. The user chose constant animation at 30 fps. The user's icons average 1.4 to 1.9 KB per frame at JPEG quality 0.5 (3 packets with the header, like the test images) and 2.0 to 2.9 KB at 0.8 (4 packets).

## 5. Typing

Normal while the probe was running. After a replug without StreamDock, typing, Command and Option were all correct, so K1Deck does not send the Mac-mode command.

## 6. Recovery

A replug works. After the probe exits, the keys show the keyboard's built-in defaults.

Open issue: at 05:28:57, 16 seconds into the key and knob test and right after a press of knob 1, the keyboard dropped off USB by itself and came back within about 15 ms. The probe reconnected. It was seen once. The kernel log had no other drop between noon the day before and the end of the test. Cause unknown.

## 7. The finished app

Measured on 2026-12-25 with the installed app, six animated icons at 30 fps, brightness 100%:

| | Result | Target |
|---|---|---|
| CPU, 45 seconds, panel closed | 5.2% of one core | under 6% |
| CPU, 10 minutes of normal use | 4.3% of one core (26.1 s in 601 s) | under 6% |
| CPU, 60 seconds on an empty page | 0.6% of one core | under 1% |
| Memory | 32 MB, steady from minute 4 | under 60 MB |
