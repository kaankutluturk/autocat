// Stand-in for the game, run by the game's own Mono: just enough types for the component to load and tap.
using System;
using System.Reflection;
using System.Threading;
using UnityEngine;

namespace BongoCat.OSSpecific {
public class GlobalKeyHook {
    public static GlobalKeyHook Instance;
    public Action<int> OnKeyPressed;
}
}

namespace BongoCat.TapTapLootIntegration {
public class Ipc {
    public static Ipc Instance;
    private int _taps;
    public void Update() {
        if (_taps > 0) {
            BongoCat.OSSpecific.GlobalKeyHook.Instance.OnKeyPressed(_taps);
            _taps = 0;
        }
    }
}
}

namespace BongoCat {
public struct TapTotals { public int Gained, Lifetime, Spent; }
public class Pets {
    public static Pets Instance;
    public TapTotals _totals;
    public bool _init = true;
}
public class Shop { public static Shop NormalShop, EmoteShop; }
public class ItemExchange { public static ItemExchange Instance; }
}

public class EmoteDonut { public static EmoteDonut Instance; }

namespace SteamTools {
public static class Game { public static class Stats { } public static class Inventory { } }
}

public static class Rig {
    // Seconds to live, then prints the taps that arrived.
    public static void Run(int seconds) {
        // The loader has to wait for the hook, as it does while the game starts.
        Thread.Sleep(1500);
        BongoCat.Pets.Instance = new BongoCat.Pets();
        BongoCat.TapTapLootIntegration.Ipc.Instance = new BongoCat.TapTapLootIntegration.Ipc();
        var hook = new BongoCat.OSSpecific.GlobalKeyHook();
        hook.OnKeyPressed = n => {
            BongoCat.Pets.Instance._totals.Gained += n;
            BongoCat.Pets.Instance._totals.Lifetime += n;
        };
        BongoCat.OSSpecific.GlobalKeyHook.Instance = hook;
        object worker = null;
        MethodInfo update = null;
        var start = DateTime.UtcNow;
        while ((DateTime.UtcNow - start).TotalSeconds < seconds) {
            Time.realtimeSinceStartup = (float)(DateTime.UtcNow - start).TotalSeconds;
            BongoCat.TapTapLootIntegration.Ipc.Instance.Update();
            if (worker == null)
                foreach (var component in GameObject.Added)
                    if (component.GetType().Name == "Worker") {
                        worker = component;
                        const BindingFlags any = BindingFlags.Instance | BindingFlags.NonPublic |
                            BindingFlags.Public;
                        worker.GetType().GetMethod("Awake", any).Invoke(worker, null);
                        update = worker.GetType().GetMethod("Update", any);
                        Console.WriteLine("component created after {0} s",
                            Time.realtimeSinceStartup.ToString("0.0"));
                    }
            if (update != null)update.Invoke(worker, null);
            // The game's background frame rate.
            Thread.Sleep(66);
        }
        Console.WriteLine("taps={0}", BongoCat.Pets.Instance._totals.Gained);
    }
}
