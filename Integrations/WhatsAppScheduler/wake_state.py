"""Read-only macOS sleep marker using public native Mach clocks."""

import ctypes
import platform


def sleep_marker():
    if platform.system() != "Darwin":
        raise RuntimeError("macos_wake_monitor_required")

    class Timebase(ctypes.Structure):
        _fields_ = [("numer", ctypes.c_uint32), ("denom", ctypes.c_uint32)]

    lib = ctypes.CDLL("/usr/lib/libSystem.B.dylib")
    lib.mach_absolute_time.restype = ctypes.c_uint64
    lib.mach_continuous_time.restype = ctypes.c_uint64
    lib.mach_timebase_info.argtypes = [ctypes.POINTER(Timebase)]
    info = Timebase()
    if lib.mach_timebase_info(ctypes.byref(info)) != 0 or info.denom == 0:
        raise RuntimeError("wake_monitor_unavailable")
    # continuous time advances during sleep; absolute time does not. Bracket
    # sampling to keep syscall latency from being confused with suspended time.
    first = lib.mach_absolute_time()
    continuous = lib.mach_continuous_time()
    last = lib.mach_absolute_time()
    scale = info.numer / info.denom / 1_000_000_000
    return {
        "sleep_seconds": (continuous - (first + last) // 2) * scale,
        "uptime": last * scale,
    }


def changed(previous, current):
    if not previous or not current:
        return True
    # A reboot/clock reset also fails closed. One millisecond is above normal
    # sampling jitter; even short suspend/resume gaps invalidate due work.
    return (
        current["uptime"] < previous["uptime"]
        or abs(current["sleep_seconds"] - previous["sleep_seconds"]) > 0.001
    )
