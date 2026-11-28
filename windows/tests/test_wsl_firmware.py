"""in_wsl.sh's firmware handling, against WSL's real kernel: python3 test_wsl_firmware.py WINDOWS_DIR

Run inside WSL as root. No adapter needed: the kernel's Wi-Fi module (cfg80211) asks for a
firmware file, regulatory.db, when it loads, so the test can see whether the kernel finds
files where in_wsl.sh puts them. Elsewhere it says SKIPPED.
"""
import os, shutil, subprocess, sys, tempfile

WIN = sys.argv[1]
SCRIPT = os.path.join(WIN, "in_wsl.sh")
ok = True


def chk(n, c, extra=""):
    global ok
    ok &= bool(c)
    print("PASS" if c else "FAIL", n, "" if c else extra, flush=True)


if os.geteuid() != 0 or not os.path.isdir("/mnt/wsl") or "microsoft" not in os.uname().release.lower():
    print("SKIPPED: needs root inside WSL")
    sys.exit(0)
try:
    from compression import zstd
except ImportError:
    zstd = None

tmp = tempfile.mkdtemp()
root, store = os.path.join(tmp, "lib-firmware"), os.path.join(tmp, "store")
env = dict(os.environ, ANYPAD_FW_ROOT=root, ANYPAD_FW_STORE=store)


def sh(code):
    p = subprocess.run(["bash", "-c", 'source "%s"; %s' % (SCRIPT, code)], env=env, capture_output=True, text=True)
    return p.returncode, p.stdout + p.stderr


def kernel_finds_regulatory_db():
    subprocess.run(["modprobe", "-r", "cfg80211"], capture_output=True)
    subprocess.run(["dmesg", "-C"])
    subprocess.run(["modprobe", "cfg80211"], check=True)
    out = ""
    for _ in range(20):
        out = subprocess.run(["dmesg"], capture_output=True, text=True).stdout
        if "regulatory.db" in out:
            break
        subprocess.run(["sleep", "0.2"])
    subprocess.run(["modprobe", "-r", "cfg80211"], capture_output=True)
    if "malformed" in out:          # found it (our test file isn't a signed database)
        return True
    if "failed to load regulatory.db" in out:
        return False
    return None


real_path = open("/sys/module/firmware_class/parameters/path").read().strip()
try:
    print("== check")
    code, out = sh("fw_have realtek")
    chk("no Realtek firmware: missing", code != 0)
    p = subprocess.run(["bash", SCRIPT, "check", "realtek"], env=env, capture_output=True, text=True)
    chk("check says what is missing", "anypad-packages-ok" not in p.stdout and "firmware for the realtek adapter" in p.stdout, p.stdout)
    p = subprocess.run(["bash", SCRIPT, "check", "intel"], env=env, capture_output=True, text=True)
    chk("Intel needs no extra package", "anypad-packages-ok" in p.stdout, p.stdout)

    os.makedirs(os.path.join(root, "rtl_bt"))
    plain = os.urandom(3000)
    packed = os.urandom(5000)
    open(os.path.join(root, "rtl_bt", "rtl8761b_config.bin"), "wb").write(plain)
    if zstd:
        open(os.path.join(root, "rtl_bt", "rtl8761b_fw.bin.zst"), "wb").write(zstd.compress(packed))
    else:
        subprocess.run(["zstd", "-q", "-o", os.path.join(root, "rtl_bt", "rtl8761b_fw.bin.zst"), "-"], input=packed, check=True)
    os.symlink("rtl8761b_fw.bin.zst", os.path.join(root, "rtl_bt", "rtl8761bu_fw.bin.zst"))
    os.symlink("does-not-exist.bin.zst", os.path.join(root, "rtl_bt", "broken.bin.zst"))
    code, out = sh("fw_have realtek")
    chk("with the files: present", code == 0, out)

    print("== setup")
    code, out = sh("fw_setup realtek")
    chk("setup runs", code == 0, out)
    s = os.path.join(store, "rtl_bt")
    chk("plain file copied", open(os.path.join(s, "rtl8761b_config.bin"), "rb").read() == plain)
    chk(".zst unpacked", open(os.path.join(s, "rtl8761b_fw.bin"), "rb").read() == packed)
    chk("link followed and unpacked", open(os.path.join(s, "rtl8761bu_fw.bin"), "rb").read() == packed)
    chk("broken link skipped, not fatal", "skipped" in out and not os.path.exists(os.path.join(s, "broken.bin")), out)
    chk("kernel pointed at /mnt/wsl", open("/sys/module/firmware_class/parameters/path").read().strip() == "/mnt/wsl/anypad-firmware")
    chk("shared through /mnt/wsl", os.path.exists("/mnt/wsl/anypad-firmware/rtl_bt/rtl8761b_fw.bin"))
    code, out = sh("fw_setup realtek")
    chk("second time: nothing to unpack, no second mount", code == 0 and "(0 file(s)" in out and
        open("/proc/mounts").read().count("/mnt/wsl/anypad-firmware") == 1, out)

    print("== the kernel finds files there")
    open(os.path.join(store, "regulatory.db"), "wb").write(os.urandom(64))
    found = kernel_finds_regulatory_db()
    chk("kernel read a file through the setup", found is True, found)

    print("== undo")
    code, out = sh("fw_undo")
    chk("undo runs", code == 0, out)
    chk("kernel path cleared", open("/sys/module/firmware_class/parameters/path").read().strip() == "")
    chk("mount gone", "/mnt/wsl/anypad-firmware" not in open("/proc/mounts").read())
    found = kernel_finds_regulatory_db()
    chk("kernel no longer finds it", found is False, found)
    code, out = sh("fw_undo")
    chk("undo twice is fine", code == 0, out)
    code, out = sh("fw_setup intel; fw_setup csr")
    chk("Intel and CSR set nothing up", code == 0 and "/mnt/wsl/anypad-firmware" not in open("/proc/mounts").read(), out)
finally:
    sh("fw_undo")
    if real_path:
        open("/sys/module/firmware_class/parameters/path", "w").write(real_path)
    shutil.rmtree(tmp, ignore_errors=True)

print("ALL PASS" if ok else "SOME FAILED")
sys.exit(0 if ok else 1)
