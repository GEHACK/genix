import asyncio
import os
import sys

import evdev
from evdev import ecodes

OUT_DIR = sys.argv[1]
INTERVAL = 10

PRINTABLE = (
    set(range(ecodes.KEY_1, ecodes.KEY_EQUAL + 1))
    | set(range(ecodes.KEY_Q, ecodes.KEY_ENTER + 1))
    | set(range(ecodes.KEY_A, ecodes.KEY_GRAVE + 1))
    | {ecodes.KEY_BACKSLASH}
    | set(range(ecodes.KEY_Z, ecodes.KEY_SLASH + 1))
    | {ecodes.KEY_SPACE}
)

keystrokes = 0
backspaces = 0


def is_keyboard(device):
    keys = device.capabilities().get(ecodes.EV_KEY, [])
    return ecodes.KEY_A in keys and ecodes.KEY_Z in keys and ecodes.KEY_SPACE in keys


async def watch(path):
    global keystrokes, backspaces
    device = evdev.InputDevice(path)
    try:
        async for event in device.async_read_loop():
            if event.type != ecodes.EV_KEY or event.value != 1:
                continue
            if event.code == ecodes.KEY_BACKSPACE:
                backspaces += 1
            elif event.code in PRINTABLE:
                keystrokes += 1
    except OSError:
        pass
    finally:
        device.close()


async def scan(tasks):
    while True:
        for path in list(tasks):
            if tasks[path].done():
                del tasks[path]
        for path in evdev.list_devices():
            if path in tasks:
                continue
            try:
                device = evdev.InputDevice(path)
                keyboard = is_keyboard(device)
                device.close()
            except OSError:
                continue
            if keyboard:
                tasks[path] = asyncio.create_task(watch(path))
        await asyncio.sleep(INTERVAL)


def write():
    final = os.path.join(OUT_DIR, "typing.prom")
    tmp = final + ".tmp"
    with open(tmp, "w") as f:
        f.write(
            "# HELP typing_keystrokes_total Printable key presses (characters, space and enter).\n"
            "# TYPE typing_keystrokes_total counter\n"
            f"typing_keystrokes_total {keystrokes}\n"
            "# HELP typing_backspaces_total Backspace presses.\n"
            "# TYPE typing_backspaces_total counter\n"
            f"typing_backspaces_total {backspaces}\n"
        )
    os.replace(tmp, final)


async def main():
    tasks = {}
    asyncio.create_task(scan(tasks))
    while True:
        write()
        await asyncio.sleep(INTERVAL)


asyncio.run(main())
