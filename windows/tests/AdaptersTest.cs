// Checks which Bluetooth adapters are found and how, from sample `usbipd list` lines.
using System;
using System.Collections.Generic;

static class AdaptersTest
{
    static bool ok = true;

    static void Chk(string name, bool good, object got = null)
    {
        ok &= good;
        Console.WriteLine((good ? "PASS " : "FAIL ") + name + (good || got == null ? "" : "  got: " + got));
    }

    static string Make(string line)
    {
        var a = Adapters.Parse(line);
        return a == null ? null : a.Make;
    }

    static int Main()
    {
        string intel = "1-14   8087:0033  Intel(R) Wireless Bluetooth(R)                                Not shared";
        string realtek = "2-3    0bda:8771  Realtek Bluetooth 5.0 Adapter                                 Shared";
        string tplink = "1-5    2357:0604  Realtek Bluetooth Adapter                                     Not shared";
        string asus = "1-6    0b05:190e  ASUS USB-BT500                                                Not shared";
        string mtk = "1-10   0e8d:0616  MediaTek Bluetooth Adapter                                    Not shared";
        string mtkRebrand = "1-10   13d3:3563  MediaTek Bluetooth Adapter                                    Not shared";
        string qca = "1-4    0cf3:e300  Qualcomm(R) Atheros(R) QCA61x4 Bluetooth 4.1                  Not shared";
        string bcm = "1-2    0a5c:21e8  Broadcom BCM20702 Bluetooth 4.0 USB Device                    Not shared";
        string csr = "1-2    0a12:0001  Generic Bluetooth Radio                                       Not shared";
        string generic = "1-9    04ca:3015  Generic Bluetooth Adapter                                     Attached";
        string pad = "1-1    045e:028e  Xbox 360 Controller for Windows                               Not shared";
        string mouse = "1-3    1532:00aa  USB Input Device, Razer Basilisk V3 Pro                       Not shared";

        Chk("Intel", Make(intel) == "intel", Make(intel));
        Chk("Realtek by name", Make(realtek) == "realtek");
        Chk("Realtek inside another brand's ID", Make(tplink) == "realtek", Make(tplink));
        Chk("a name without Bluetooth is not an adapter", Adapters.Parse(asus) == null);
        Chk("MediaTek", Make(mtk) == "mediatek");
        Chk("MediaTek inside another brand's ID", Make(mtkRebrand) == "mediatek", Make(mtkRebrand));
        Chk("Qualcomm", Make(qca) == "qualcomm");
        Chk("Broadcom", Make(bcm) == "broadcom");
        Chk("CSR by its USB ID", Make(csr) == "csr", Make(csr));
        Chk("unknown make", Make(generic) == "other", Make(generic));
        Chk("gamepad is not an adapter", Adapters.Parse(pad) == null);
        Chk("mouse is not an adapter", Adapters.Parse(mouse) == null);
        Chk("persisted section ignored", Adapters.Parse("{a1b2c3d4-0000-1111-2222-333344445555}  Intel(R) Wireless Bluetooth(R)") == null);

        var a = Adapters.Parse(intel);
        Chk("fields", a.BusId == "1-14" && a.Vid == "8087" && a.Pid == "0033" && a.Name == "Intel(R) Wireless Bluetooth(R)" && !a.Attached,
            a.BusId + " " + a.Vid + ":" + a.Pid + " [" + a.Name + "]");
        Chk("attached seen", Adapters.Parse(generic).Attached);
        Chk("Intel is tested", a.Tested && a.Describe() == "Intel adapter");
        Chk("Realtek says untested", Adapters.Parse(realtek).Describe() == "Realtek adapter (untested; should work)");
        Chk("MediaTek says why not", !Adapters.Parse(mtk).Supported && Adapters.Parse(mtk).Describe().Contains("doesn't work in WSL"));

        Func<string[], Adapter> pick = lines => Adapters.Pick(Adapters.Find(lines));
        Chk("this PC: Intel among other devices", pick(new[] { "Connected:", "BUSID  VID:PID    DEVICE    STATE", pad, mouse, intel, "", "Persisted:" }).BusId == "1-14");
        Chk("only a Realtek dongle", pick(new[] { pad, tplink }).Make == "realtek");
        Chk("MediaTek laptop plus a Realtek dongle: the dongle", pick(new[] { mtk, tplink }).Make == "realtek");
        Chk("two known makes: must choose", pick(new[] { intel, tplink }) == null);
        Chk("a known make beats an unknown one", pick(new[] { generic, intel }).Make == "intel");
        Chk("only MediaTek: none", pick(new[] { mtk }) == null);
        Chk("why: only MediaTek", Adapters.WhyNone(Adapters.Find(new[] { mtk })).Contains("MediaTek"));
        Chk("why: nothing", Adapters.WhyNone(Adapters.Find(new[] { pad })) == "No USB Bluetooth adapter found");
        Chk("why: two", Adapters.WhyNone(Adapters.Find(new[] { intel, tplink })).StartsWith("More than one"));

        Console.WriteLine(ok ? "ALL PASS" : "SOME FAILED");
        return ok ? 0 : 1;
    }
}
