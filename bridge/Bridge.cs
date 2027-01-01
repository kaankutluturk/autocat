using System;
using System.IO;
using System.IO.Pipes;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Collections;
using UnityEngine;
using AutoCat.Diagnostics;

namespace AutocatBridge {
public static class Entry {
    static bool installed;
    static object keyHook;
    static FieldInfo keyEvent;
    static Action<int> callback;

    public static void Load() {
        lock (typeof(Entry)) {
            if (installed)return;
            Assembly game = null;
            foreach (var a in AppDomain.CurrentDomain.GetAssemblies())
                if (a.GetName(false).Name == "Assembly-CSharp")game = a;
            if (game == null)throw new Exception("Bongo Cat not initialized");
            var type = game.GetType("BongoCat.OSSpecific.GlobalKeyHook", true, false);
            keyHook = type.GetField("Instance", BindingFlags.Public | BindingFlags.Static).GetValue(null);
            if (keyHook == null)throw new Exception("Input hook not initialized");
            keyEvent = type.GetField("OnKeyPressed", BindingFlags.Public | BindingFlags.Instance);
            var current = (Delegate)keyEvent.GetValue(keyHook);
#if AUTOCAT_MAC
            // The loader can run while the game is still starting; the cat subscribes last.
            if (current == null)throw new Exception("Input hook not initialized");
#endif
            if (current != null)
                foreach (var d in current.GetInvocationList())
                    if (d.Method.DeclaringType.Namespace == "AutocatBridge")
                        current = Delegate.Remove(current, d);
            callback = Install;
            keyEvent.SetValue(keyHook, Delegate.Combine(current, callback));
            installed = true;
#if AUTOCAT_MAC
            Wake(game);
#endif
        }
    }

#if AUTOCAT_MAC
    // The Mac build has no tap pipe to wake the callback with, but the component that owned it still turns
    // a queued tap into one key event on the main thread. Without it the player's next tap does the same.
    static void Wake(Assembly game) {
        try {
            var ipc = game.GetType("BongoCat.TapTapLootIntegration.Ipc", true, false);
            var instance = ipc.GetField("Instance", BindingFlags.Public | BindingFlags.Static).GetValue(null);
            if (instance != null)
                ipc.GetField("_taps", BindingFlags.NonPublic | BindingFlags.Instance).SetValue(instance, 1);
        } catch (Exception) {
            // Then the next tap wakes it.
        }
    }

    // Sends taps the way the game's own input hook does. Main thread only.
    internal static void Tap(int count) {
        var listeners = (Action<int>)keyEvent.GetValue(keyHook);
        if (listeners != null)listeners(count);
    }
#endif

    static void Install(int taps) {
        keyEvent.SetValue(keyHook, Delegate.Remove((Delegate)keyEvent.GetValue(keyHook), callback));
        try {
            foreach (var obj in Resources.FindObjectsOfTypeAll(typeof(GameObject))) {
                var previous = (GameObject)obj;
                if (previous.name == "autocat.xyz.runtime")UnityEngine.Object.Destroy(previous);
            }
            var go = new GameObject("autocat.xyz.runtime");
            UnityEngine.Object.DontDestroyOnLoad(go);
            go.AddComponent<Worker>();
        } catch (Exception) {
            // The next attach starts over.
            installed = false;
        }
    }

    internal static void Removed() { installed = false; }
}

public sealed partial class Worker : MonoBehaviour {
#if AUTOCAT_MAC
    static uint GetCurrentProcessId() { return (uint)System.Diagnostics.Process.GetCurrentProcess().Id; }
#else
    [System.Runtime.InteropServices.DllImport("kernel32.dll")]
    static extern uint GetCurrentProcessId();
#endif
    internal volatile bool running, gifts, exchange, closed, emoting, instaGift, pawPass;
#if AUTOCAT_MAC
    // The Mac build has no tap pipe, so its menu asks for taps here.
    internal volatile bool clicking;
    volatile int tapRate = 1;
    double tapFraction;
    float tapAt;
    long tapsSent;
    const long TapCeiling = 2000000000;
#endif
    // 0 none, 1 normal shop, 2 emote shop.
    internal volatile int giftButton;
    float giftButtonSince = -1;
    volatile string state = "WAIT";
    string problem = "";
    string lastDiagnosticCommand = "";
    Thread thread;
#if AUTOCAT_MAC
    IDisposable pipe;
#else
    NamedPipeServerStream pipe;
#endif
    readonly object gate = new object();
    long lastContact = DateTime.UtcNow.Ticks;
    float nextRead, nextGift, nextExchange;
    double nextEmote;
    const float tapScale = 1; // Tap ingress is independent of rendering FPS.
    float lastFrame, windowTime, windowWorst, frameAverage, framePeak, emoteBudget = 20;
    int windowFrames, slowWindows;
    volatile int emoteRate = 1;
    int claims, trades, emoteCalls, emoteTotal = -1;
    bool ownSlots;
    object[] ownedItems;
    long[] ownedAmounts;
    int nextGroup;
    object pendingGift;
    long pendingTokens;
    bool pendingEmote, nextGiftEmote;
    float giftSubmitted;
    long normalTokens, emoteTokens;
    PawPassClaim pawPassClaim;
    volatile bool pawPassReleased;
    Assembly game;
    Type petsType, shopType, exchangeType, donutType, statsType;
    readonly DictionaryCache cache = new DictionaryCache();

    void Awake() {
        DiagnosticStartup();
        try {
            foreach (var a in AppDomain.CurrentDomain.GetAssemblies())
                if (a.GetName(false).Name == "Assembly-CSharp")game = a;
            if (game == null)throw new Exception("Game assembly unavailable");
            donutType = game.GetType("EmoteDonut", true, false);
            statsType = game.GetType("SteamTools.Game+Stats", true, false);
            petsType = game.GetType("BongoCat.Pets", true, false);
            shopType = game.GetType("BongoCat.Shop", true, false);
            exchangeType = game.GetType("BongoCat.ItemExchange", true, false);
            thread = new Thread(Server);
            thread.IsBackground = true;
            thread.Start();
        } catch (Exception e) {
            problem = e.Message;
            diagnostics.Fault("Runtime", "initialization.failed", e);
        }
    }

    object Field(object obj, string name) { return cache.Field(obj.GetType(), name).GetValue(obj); }
    object Static(Type type, string name) { return cache.Field(type, name).GetValue(null); }
    static readonly object[] NoArgs = new object[0];
    object Call(object obj, string name) { return cache.Method(obj.GetType(), name, 0).Invoke(obj, NoArgs); }

    object Call(object obj, string name, params object[] args) {
        return cache.Method(obj.GetType(), name, args.Length).Invoke(obj, args);
    }

    int Number(object obj, string name) { return Convert.ToInt32(Field(obj, name)); }
    bool Flag(object obj, string name) { return (bool)Field(obj, name); }

    // The game's own duplicate list (keeps one copy, honors its favorite and event filters), limited to one group
    // and quality. SlotDuplicates would follow the open inventory tab, which belongs to the player.
    void SlotGroupDuplicates(object ex, object group, object quality) {
        foreach (var item in (IEnumerable)Call(ex, "GetDuplicateItems", true)) {
            if (!group.Equals(Field(item, "ExchangeGroup")) || !quality.Equals(Field(item, "QualityCategory")))
                continue;
            long spare = (long)Call(Field(item, "RuntimeData"), "GetTotalQuantity") -
                (long)Field(item, "CurrentlyInTrash") - 1;
            // SlotItem stops by itself once every slot is taken.
            if (spare > 0)Call(ex, "SlotItem", item, spare);
        }
    }

    // The game reads this saved option only once its settings panel has been shown.
    void LoadEventFilter(object ex) {
        var toggle = Field(ex, "_excludeEventItems");
        int saved = PlayerPrefs.GetInt((string)Field(toggle, "_playerPrefsKey"), Flag(toggle, "_defaultValue") ? 1 : 0);
        cache.Field(toggle.GetType(), "_value").SetValue(toggle, saved == 1);
    }

#if AUTOCAT_MAC
    internal static int TapGrant(ref double fraction, double seconds, int rate, long budget) {
        fraction += Math.Min(0.25, Math.Max(0, seconds)) * Math.Max(1, rate);
        int request = (int)fraction;
        fraction -= request;
        return (int)Math.Max(0, Math.Min(request, budget));
    }

    void Taps() {
        float now = Time.realtimeSinceStartup;
        if (!running || !clicking) {
            tapFraction = 0;
            tapAt = now;
            return;
        }
        if (now - tapAt < 0.1f)return;
        try {
            var pets = Static(petsType, "Instance");
            if (pets == null || !Flag(pets, "_init")) {
                tapAt = now;
                return;
            }
            var totals = Field(pets, "_totals");
            long budget = TapCeiling - Math.Max(Number(totals, "Gained"), Number(totals, "Lifetime"));
            int count = TapGrant(ref tapFraction, now - tapAt, tapRate, budget);
            tapAt = now;
            if (count == 0)return;
            Entry.Tap(count);
            tapsSent += count;
            if (problem.StartsWith("Clicks:"))problem = "";
        } catch (Exception e) {
            tapAt = now;
            problem = "Clicks: " + (e.InnerException ?? e).Message;
            diagnostics.Fault("Clicks", "tap.failed", e);
        }
    }
#endif

    void Update() {
        if (closed) {
            Destroy(gameObject);
            return;
        }
        if (!running || !emoting)emoteBudget = emoteRate;
        if (!running) {
            slowWindows = 0;
        }
        float nowFrame = Time.realtimeSinceStartup;
        if (lastFrame > 0) {
            float dt = nowFrame - lastFrame;
            windowTime += dt;
            windowFrames++;
            if (dt > windowWorst)windowWorst = dt;
        }
        lastFrame = nowFrame;
        if (windowTime >= 0.5f) {
            frameAverage = windowTime / Math.Max(1, windowFrames);
            framePeak = windowWorst;
#if AUTOCAT_MAC
            // The game lowers its own frame rate in the background; only time beyond that target is load.
            int target = Application.targetFrameRate;
            float paced = target > 0 ? Math.Max(0, 1f / target - 1f / 60) : 0;
            float average = frameAverage - paced, peak = framePeak - paced;
            if (average > 0.028f)slowWindows++;
            else slowWindows = 0;
            if (slowWindows >= 3 || average > 0.045f) {
                emoteBudget = Math.Max(0.25f, emoteBudget * 0.65f);
            } else if (average < 0.022f && peak < 0.04f) {
#else
            if (frameAverage > 0.028f)slowWindows++;
            else slowWindows = 0;
            if (slowWindows >= 3 || frameAverage > 0.045f) {
                emoteBudget = Math.Max(0.25f, emoteBudget * 0.65f);
            } else if (frameAverage < 0.022f && framePeak < 0.04f) {
#endif
                if (running && emoting)
                    emoteBudget = Math.Min(emoteRate, emoteBudget + Math.Max(2, emoteRate * 0.1f));
            }
            windowTime = 0;
            windowFrames = 0;
            windowWorst = 0;
        }
        if (DateTime.UtcNow.Ticks - Interlocked.Read(ref lastContact) > TimeSpan.FromSeconds(4).Ticks) {
            if (running)
                diagnostics.Write(LogLevel.Warn, "Connection", "watchdog.paused", "No contact for 4 seconds");
            running = false;
            gifts = false;
            pawPass = false;
#if AUTOCAT_MAC
            instaGift = false;
#endif
        }
#if !AUTOCAT_MAC
        // On macOS attaching again needs a password, so the paused component waits for the menu to return.
        if (DateTime.UtcNow.Ticks - Interlocked.Read(ref lastContact) > TimeSpan.FromSeconds(30).Ticks) {
            diagnostics.Write(LogLevel.Warn, "Connection", "watchdog.closed", "No contact for 30 seconds");
            closed = true;
            return;
        }
#else
        Taps();
#endif
        try {
            if (problem.StartsWith("Emotes:"))problem = "";
            float slice = Time.realtimeSinceStartup;
            if (!running || !emoting)nextEmote = slice;
            int burst = 0;
#if AUTOCAT_MAC
            // At a low frame rate two per frame would cap the rate the menu promises.
            int perFrame = Math.Max(2, (int)Math.Ceiling(emoteRate * Math.Min(0.1f, frameAverage)));
#else
            const int perFrame = 2;
#endif
            bool emoteResolved = false;
            object frameEmote = null;
            while (running && emoting && emoteTotal < 2000000000 && Time.realtimeSinceStartup >= nextEmote &&
                    burst++ < (emoteRate > 200 ? 64 : perFrame) && Time.realtimeSinceStartup - slice < 0.001f) {
                nextEmote += 1.0 / Math.Max(0.25, Math.Min(emoteBudget, emoteRate));
                if (!emoteResolved) {
                    emoteResolved = true;
                    var donut = Static(donutType, "Instance");
                    if (donut != null) {
                        var entries = (IList)Field(donut, "_entries");
                        int dead = 0;
                        for (int i = 0; i < entries.Count; i++) {
                            var entry = entries[i];
                            if (entry as Component == null) {
                                entries.RemoveAt(i--);
                                dead++;
                                continue;
                            }
                            if (frameEmote != null)continue;
                            // Consumables include the snowball, whose entry starts aiming instead of playing.
                            var item = Field(entry, "SteamItem");
                            if (item != null && !(bool)Call(item, "get_IsConsumable"))frameEmote = entry;
                        }
                        if (dead > 0) {
                            try {
                                Call(donut, "RearrangeEmotes");
                            } catch (Exception e) {
                                diagnostics.Fault("Emotes", "wheel.rearrange.failed", e);
                            }
                            EmoteDiagnostic("pruned dead wheel entries=" + dead.ToString());
                        }
                    }
                }
                if (frameEmote == null)problem = "Emotes: equip a non-consumable emote";
                else {
                    try {
                        var spawner = (Component)Field(frameEmote, "_emoteSpawner");
                        if (spawner != null && spawner.gameObject.activeInHierarchy) {
                            Call(frameEmote, "SpawnEmoteParticle");
                            emoteCalls++;
                        } else problem = "Emotes: cat is inactive";
                    } catch (Exception spawnEx) {
                        frameEmote = null;
                        problem = "Emotes: equip a non-consumable emote";
                        EmoteDiagnostic("stale frameEmote at spawn: " +
                            ((spawnEx.InnerException ?? spawnEx).GetType().Name) + " " +
                            ((spawnEx.InnerException ?? spawnEx).Message));
                    }
                }
            }
            if (nextEmote < Time.realtimeSinceStartup)nextEmote = Time.realtimeSinceStartup;
        } catch (Exception e) {
            var real = e.InnerException ?? e;
            problem = "Emotes: " + real.Message;
            diagnostics.Fault("Emotes", "update.failed", real);
        }

        if (Time.realtimeSinceStartup < nextRead)return;
        nextRead = Time.realtimeSinceStartup + 0.1f;
        try {
            var pets = Static(petsType, "Instance");
            var normal = Static(shopType, "NormalShop");
            var emote = Static(shopType, "EmoteShop");
            var ex = Static(exchangeType, "Instance");
            if (pets == null || normal == null || emote == null || ex == null || !Flag(pets, "_init")) {
                state = "WAIT";
                diagnostics.Limited(LogLevel.Warn, "State", "not.ready",
                    "Required game instances or Pets initialization unavailable");
                return;
            }
            bool nReady = (bool)Call(normal, "get_CanGetChest"), eReady = (bool)Call(emote, "get_CanGetChest");
            // TapTotals is a struct. Read one snapshot after initialization, never cache the boxed value.
            var totals = Field(pets, "_totals");
            int gained = Number(totals, "Gained"), lifetime = Number(totals, "Lifetime"),
                spent = Number(totals, "Spent");
            normalTokens = Tokens(false);
            emoteTokens = Tokens(true);
            try {
                if (pendingGift != null) {
                    long tokens = pendingEmote ? emoteTokens : normalTokens;
                    if (tokens < pendingTokens) {
                        diagnostics.Values(LogLevel.Info, "Gifts", "token.consumption.observed",
                            "request={0} emote={1} before={2} after={3}; source=Steam-inventory-cache; reward identity unverified",
                            giftRequestId, pendingEmote ? 1 : 0, pendingTokens, tokens);
                        pendingGift = null;
                        nextGift = Time.realtimeSinceStartup + 2;
                        if (problem == "Gift not confirmed; retry delayed")problem = "";
                    } else if (Time.realtimeSinceStartup - giftSubmitted > 30) {
                        diagnostics.Values(LogLevel.Warn, "Gifts", "request.unconfirmed",
                            "request={0} retryDelaySeconds=60", giftRequestId);
                        pendingGift = null;
                        nextGift = Time.realtimeSinceStartup + 60;
                        problem = "Gift not confirmed; retry delayed";
                    }
                }
                if (giftButton != 0)GiftButton(normal, emote);
                if ((gifts || instaGift) && pendingGift == null && Time.realtimeSinceStartup >= nextGift &&
                        !(bool)Static(game.GetType("Steam.ChestExchanger", true, false), "IsExchanging")) {
                    nextGift = Time.realtimeSinceStartup + 2;
                    for (int attempt = 0; attempt < 2; attempt++) {
                        bool isEmote = attempt == 0 ? nextGiftEmote : !nextGiftEmote;
                        var shop = isEmote ? emote : normal;
                        var item = Field(shop, "_shopItem");
                        long tokens = isEmote ? emoteTokens : normalTokens;
                        if (Flag(shop, "_openingChest") || Flag(item, "_waitingForServer"))continue;
                        if (instaGift && tokens > 0 && Number(shop, "StockRefreshTimeLeft") > 0) {
                            int oldTimer = Number(shop, "StockRefreshTimeLeft");
                            cache.Field(shop.GetType(), "StockRefreshTimeLeft").SetValue(shop, 0);
                            diagnostics.Values(LogLevel.Info, "InstaGift", "timer.applied",
                                "emote={0} oldSeconds={1} readback={2}; source=process-memory",
                                isEmote ? 1 : 0, oldTimer, Number(shop, "StockRefreshTimeLeft"));
                        }
                        if (gifts && !PawPassPending && tokens > 0 && (bool)Call(shop, "get_CanGetChest")) {
                            pendingGift = shop;
                            pendingEmote = isEmote;
                            pendingTokens = tokens;
                            giftSubmitted = Time.realtimeSinceStartup;
                            nextGiftEmote = !isEmote;
                            giftRequestId++;
                            diagnostics.Values(LogLevel.Info, "Gifts", "request.started",
                                "request={0} emote={1} tokensBefore={2}", giftRequestId, isEmote ? 1 : 0,
                                tokens);
                            Call(item, "Buy");
                            diagnostics.Values(LogLevel.Info, "Gifts", "request.submitted",
                                "request={0}; native Buy returned; outcome pending", giftRequestId);
                            claims++;
                            break;
                        }
                    }
                }
            } catch (Exception e) {
                diagnostics.Fault("Gifts", "request.failed", e);
                problem = "Gifts: " + (e.InnerException ?? e).Message;
            }
            try {
                if (problem.StartsWith("Manual exchange") && !(bool)Call(ex, "get_HasItemsSlotted"))
                    problem = "";
                if (running && exchange && !PawPassPending && Time.realtimeSinceStartup >= nextExchange &&
                        !Flag(ex, "_isExchanging")) {
                    nextExchange = Time.realtimeSinceStartup + 5;
                    if (problem.StartsWith("Exchange:"))problem = "";
                    bool has = (bool)Call(ex, "get_HasItemsSlotted");
                    if (!has)ownSlots = false;
                    if (has && (!ownSlots || !SameSelection(ex))) {
                        ownSlots = false;
                        problem = "Manual exchange selection: clear slots to resume";
                    } else {
                        // Clean up only our unchanged selection after completion or a failed attempt.
                        if (has) {
                            Call(ex, "UnslotAllItems");
                            ownSlots = false;
                        }
                        PruneDestroyedInventoryCallbacks();
                        LoadEventFilter(ex);
                        int group = nextGroup;
                        nextGroup = nextGroup == 0 ? 1 : 0;
                        var ready = cache.Method(ex.GetType(), "TryGetFillableQuality", 2);
                        // By name: the game has renumbered this enum before.
                        object[] arguments = {
                            Enum.Parse(ready.GetParameters()[0].ParameterType, group == 0 ? "Cosmetics" : "Emotes"),
                            null
                        };
                        if ((bool)ready.Invoke(ex, arguments)) {
                            try {
                                SlotGroupDuplicates(ex, arguments[0], arguments[1]);
                            } finally {
                                RememberSelection(ex);
                            }
                            ExchangeLog("slotted=" + ownSlots.ToString() + " possible=" +
                                Number(ex, "_possibleExchanges").ToString() + " group=" + group.ToString());
                            if (ownSlots && Number(ex, "_possibleExchanges") > 0 && !Flag(ex, "_isExchanging")) {
                                StartBackgroundExchange(ex);
                                // Keep ownership until the game finishes; do not label leftovers manual.
                            } else if (ownSlots && SameSelection(ex)) {
                                Call(ex, "UnslotAllItems");
                                ownSlots = false;
                            }
                        }
                    }
                }
            } catch (Exception e) {
                problem = "Exchange: " + (e.InnerException ?? e).Message;
                diagnostics.Fault("Exchange", "operation.failed", e);
            }
            try {
                bool claimPass = running && pawPass, busy = false, unread = false;
                if (pawPassReleased) {
                    pawPassReleased = false;
                    if (pawPassClaim != null)pawPassClaim.Release();
                }
                if (claimPass)
                    try {
                        // One Steam inventory exchange started here at a time: gift, duplicate exchange or PawPass.
                        busy = InventoryRequestActive(normal, emote, ex);
                    } catch (Exception e) {
                        // Unknown counts as busy; a claim already started is still followed below.
                        busy = unread = true;
                        diagnostics.Limited(LogLevel.Warn, "PawPass", "busy.read.failed",
                            (e.InnerException ?? e).Message);
                    }
                if (claimPass || pawPassClaim != null) {
                    if (pawPassClaim == null)pawPassClaim = new PawPassClaim(game);
                    pawPassClaim.Tick(claimPass, busy, Time.realtimeSinceStartup);
                    if (unread && !pawPassClaim.Pending)pawPassClaim.Status = "pawpass not ready";
                }
            } catch (Exception e) {
                diagnostics.Fault("PawPass", "tick.failed", e);
            }
            var stat = Static(statsType, "EmotesUsed");
            emoteTotal = (int)Call(stat, "IntValue");
            DiagnosticState(nReady, eReady, lifetime);
            state = String.Join("|", new[] {
                "OK",
                gained.ToString(),
                lifetime.ToString(),
                spent.ToString(),
                nReady ? "1" : "0",
                eReady ? "1" : "0",
                Number(normal, "StockRefreshTimeLeft").ToString(),
                Number(emote, "StockRefreshTimeLeft").ToString(),
                Number(ex, "_possibleExchanges").ToString(),
                claims.ToString(),
                trades.ToString(),
                Convert.ToBase64String(Encoding.UTF8.GetBytes(problem)),
                emoteTotal.ToString(),
                emoteCalls.ToString(),
                tapScale.ToString(System.Globalization.CultureInfo.InvariantCulture),
                (frameAverage * 1000).ToString(System.Globalization.CultureInfo.InvariantCulture),
                (framePeak * 1000).ToString(System.Globalization.CultureInfo.InvariantCulture),
                emoteBudget.ToString(System.Globalization.CultureInfo.InvariantCulture),
                normalTokens.ToString(),
                emoteTokens.ToString(),
                Convert.ToBase64String(Encoding.UTF8.GetBytes(pawPassClaim == null ? "" : pawPassClaim.Status))
            });
        } catch (Exception e) {
            diagnostics.Fault("State", "read.failed", e);
            problem = (e.InnerException ?? e).Message;
            state = "ERROR|" + Convert.ToBase64String(Encoding.UTF8.GetBytes(problem));
            running = false;
        }
    }

    void PruneDestroyedInventoryCallbacks() {
        var inventory = Static(game.GetType("BongoCat.CatInventory", true, false), "Instance");
        int removed = 0;
        foreach (var item in (IEnumerable)Field(inventory, "Items")) {
            var field = cache.Field(item.GetType(), "OnItemUpdated");
            var callbacks = (Delegate)field.GetValue(item);
            if (callbacks == null)continue;
            foreach (var callback in callbacks.GetInvocationList()) {
                var target = callback.Target as Component;
                if (!System.Object.ReferenceEquals(target, null) && target == null) {
                    callbacks = Delegate.Remove(callbacks, callback);
                    removed++;
                }
            }
            field.SetValue(item, callbacks);
        }
        if (removed > 0)ExchangeLog("removed destroyed inventory callbacks=" + removed.ToString());
    }

    void ExchangeLog(string message) {
        diagnostics.Limited(LogLevel.Info, "Exchange", "state", message);
    }

    void EmoteDiagnostic(string message) {
        diagnostics.Limited(LogLevel.Warn, "Emotes", "condition", message);
    }

    void StartBackgroundExchange(object ex) {
        var method = cache.Method(ex.GetType(), "ExchangeRoutine", 2);
        var items = (IList)Activator.CreateInstance(method.GetParameters()[0].ParameterType);
        foreach (var slot in (IEnumerable)Field(ex, "_exchangeSlots")) {
            var item = Field(slot, "ItemSlotted");
            if (item != null)items.Add(item);
        }
        int possible = Number(ex, "_possibleExchanges");
        if (items.Count == 0 || possible <= 0 || Flag(ex, "_isExchanging"))return;
        var routine = (IEnumerator)method.Invoke(ex, new object[] {items, possible});
        var go = new GameObject("autocat.exchange.request");
        UnityEngine.Object.DontDestroyOnLoad(go);
        var observation = ObserveExchangeStart(items, possible);
        go.AddComponent<ExchangeRunner>().Begin(routine, () => {
            // The game emptied the slots; whatever is slotted next belongs to the player.
            if (!(bool)Call(ex, "get_HasItemsSlotted"))ownSlots = false;
            ObserveExchangeEnd(observation);
        });
    }

    // Skips the shop timer, then buys one chest once the game marks it ready.
    void GiftButton(object normal, object emote) {
        bool isEmote = giftButton == 2;
        string kind = isEmote ? "emote" : "normal";
        var shop = isEmote ? emote : normal;
        var item = Field(shop, "_shopItem");
        long tokens = isEmote ? emoteTokens : normalTokens;
        float now = Time.realtimeSinceStartup;
        if (giftButtonSince < 0) {
            giftButtonSince = now;
            if (problem.StartsWith("Gift button:"))problem = "";
        }
        if (tokens <= 0 || now - giftButtonSince > 5) {
            string failure = tokens <= 0 ? "no " + kind + " gift tokens" : kind + " gift not ready, try again";
            diagnostics.Write(LogLevel.Warn, "Gifts", "button.failed", failure);
            problem = "Gift button: " + failure;
            ClearGiftButton();
            return;
        }
        if (pendingGift != null || PawPassPending || Flag(shop, "_openingChest") || Flag(item, "_waitingForServer") ||
                (bool)Static(game.GetType("Steam.ChestExchanger", true, false), "IsExchanging"))return;
        if (Number(shop, "StockRefreshTimeLeft") > 0) {
            cache.Field(shop.GetType(), "StockRefreshTimeLeft").SetValue(shop, 0);
            diagnostics.Values(LogLevel.Info, "Gifts", "button.timer.applied", "emote={0}", isEmote ? 1 : 0);
            return;
        }
        if (!(bool)Call(shop, "get_CanGetChest"))return;
        pendingGift = shop;
        pendingEmote = isEmote;
        pendingTokens = tokens;
        giftSubmitted = now;
        giftRequestId++;
        ClearGiftButton();
        diagnostics.Values(LogLevel.Info, "Gifts", "request.started",
            "request={0} emote={1} tokensBefore={2} source=button", giftRequestId, isEmote ? 1 : 0, tokens);
        Call(item, "Buy");
        diagnostics.Values(LogLevel.Info, "Gifts", "request.submitted",
            "request={0}; native Buy returned; outcome pending", giftRequestId);
        claims++;
    }

    void ClearGiftButton() {
        giftButton = 0;
        giftButtonSince = -1;
    }

    bool PawPassPending { get { return pawPassClaim != null && pawPassClaim.Pending; } }

    bool InventoryRequestActive(object normal, object emote, object ex) {
        if (pendingGift != null || Flag(ex, "_isExchanging") ||
                (bool)Static(game.GetType("Steam.ChestExchanger", true, false), "IsExchanging"))return true;
        foreach (var shop in new[] {normal, emote})
            if (Flag(shop, "_openingChest") || Flag(Field(shop, "_shopItem"), "_waitingForServer"))return true;
        foreach (var o in exchangeObservations)
            if (!o.Completed)return true;
        return false;
    }

    long Tokens(bool emote) {
        return (long)Call(Static(game.GetType("SteamTools.Game+Inventory", true, false),
            emote ? "Emote_Chest_Token" : "Chest_Token"), "GetTotalQuantity");
    }

    void RememberSelection(object ex) {
        var slots = (IList)Field(ex, "_exchangeSlots");
        ownedItems = new object[slots.Count];
        ownedAmounts = new long[slots.Count];
        ownSlots = false;
        for (int i = 0; i < slots.Count; i++) {
            ownedItems[i] = Field(slots[i], "ItemSlotted");
            ownedAmounts[i] = (long)Field(slots[i], "_slottedAmount");
            if (ownedItems[i] != null)ownSlots = true;
        }
    }

    bool SameSelection(object ex) {
        var slots = (IList)Field(ex, "_exchangeSlots");
        if (ownedItems == null || slots.Count != ownedItems.Length)return false;
        for (int i = 0; i < slots.Count; i++)
            if (!System.Object.ReferenceEquals(ownedItems[i], Field(slots[i], "ItemSlotted")) ||
                    ownedAmounts[i] != (long)Field(slots[i], "_slottedAmount"))return false;
        return true;
    }

#if AUTOCAT_MAC
    // A named pipe is a Unix socket here. Mono's own pipe server aborts the game when it serves a second
    // connection, so this listens at the same address with a plain socket.
    System.Net.Sockets.Socket listener;

    // Ends the wait in Accept at once by connecting to it.
    void Wake() {
        try {
            using (var self = new System.Net.Sockets.Socket(System.Net.Sockets.AddressFamily.Unix,
                    System.Net.Sockets.SocketType.Stream, System.Net.Sockets.ProtocolType.IP))
                self.Connect(new System.Net.Sockets.UnixDomainSocketEndPoint(ControlPath()));
        } catch (Exception) {
        }
    }

    static string ControlPath() {
        return Path.Combine(Path.GetTempPath(), "CoreFxPipe_autocat-control-" + GetCurrentProcessId().ToString());
    }

    Stream Accept() {
        if (listener == null) {
            string path = ControlPath();
            File.Delete(path);
            var created = new System.Net.Sockets.Socket(System.Net.Sockets.AddressFamily.Unix,
                System.Net.Sockets.SocketType.Stream, System.Net.Sockets.ProtocolType.IP);
            try {
                created.Bind(new System.Net.Sockets.UnixDomainSocketEndPoint(path));
                created.Listen(4);
            } catch {
                created.Close();
                throw;
            }
            listener = created;
        }
        // Closing a listening Unix socket does not wake a blocked accept on macOS, so this never blocks for long.
        while (!listener.Poll(200000, System.Net.Sockets.SelectMode.SelectRead))
            if (closed)return null;
        if (closed)return null;
        var stream = new System.Net.Sockets.NetworkStream(listener.Accept(), true);
        lock (gate) {
            if (closed) {
                stream.Dispose();
                return null;
            }
            pipe = stream;
        }
        return stream;
    }
#endif

    void Server() {
        while (!closed) {
            try {
#if AUTOCAT_MAC
                using (var p = Accept()) {
                    if (p == null)break;
#else
                using (var p = new NamedPipeServerStream("autocat-control-" + GetCurrentProcessId().ToString(),
                        PipeDirection.InOut, 1, PipeTransmissionMode.Byte, PipeOptions.Asynchronous)) {
                    lock (gate) {
                        if (closed)return;
                        pipe = p;
                    }
                    p.WaitForConnection();
#endif
                    using (var reader = new StreamReader(p, Encoding.UTF8, false, 1024, true))
                        using (var writer = new StreamWriter(p, new UTF8Encoding(false), 1024, true)) {
                            writer.AutoFlush = true;
                            int lastGiftCode = 0;
                            bool giftCodeSeen = false;
#if AUTOCAT_MAC
                            while (!closed) {
#else
                            while (!closed && p.IsConnected) {
#endif
                                var line = reader.ReadLine();
                                if (line == null)break;
                                Interlocked.Exchange(ref lastContact, DateTime.UtcNow.Ticks);
                                if (line.StartsWith("LOG|")) {
                                    try {
                                        var logArgs = line.Split('|');
                                        int level;
                                        if (logArgs.Length != 4 || !int.TryParse(logArgs[2], out level))
                                            throw new ArgumentException("Invalid LOG command");
                                        ConfigureDiagnostics(logArgs[1], level, logArgs[3]);
                                        writer.WriteLine("LOGOK");
                                    } catch (Exception e) {
                                        diagnostics.Fault("Logger", "configuration.failed", e);
                                        writer.WriteLine("LOGERROR");
                                    }
                                    continue;
                                }
                                if (line == "UNLOAD") {
                                    diagnostics.Write(LogLevel.Info, "Runtime", "unload.requested",
                                        "Control command");
                                    running = false;
                                    closed = true;
                                    writer.WriteLine("BYE");
                                    break;
                                }
                                bool changedDiagnosticCommand = line != lastDiagnosticCommand;
                                var values = line.Split('|');
#if AUTOCAT_MAC
                                if ((values.Length >= 8 && values.Length <= 10 || values.Length == 12) &&
                                        values[0] == "SET") {
#else
                                if (values.Length >= 8 && values.Length <= 10 && values[0] == "SET") {
#endif
                                    running = values[1] == "1";
                                    gifts = values[2] == "1";
                                    exchange = values[3] == "1";
                                    emoting = values[4] == "1";
                                    instaGift = values[6] == "1";
                                    // Field 7 is reserved for compatibility.
                                    pawPass = values.Length > 8 && values[8] == "1";
                                    int giftCode;
                                    if (values.Length > 9 && int.TryParse(values[9], out giftCode)) {
                                        // A new connection adopts the current code instead of replaying a press.
                                        if (giftCodeSeen && giftCode != lastGiftCode) {
                                            giftButton = (giftCode & 1) == 1 ? 2 : 1;
                                            diagnostics.Values(LogLevel.Info, "Gifts", "button.received",
                                                "emote={0}", giftCode & 1);
                                        }
                                        lastGiftCode = giftCode;
                                        giftCodeSeen = true;
                                    }
                                    if (!running || !pawPass)pawPassReleased = true;
                                    int parsed;
#if AUTOCAT_MAC
                                    // Fields eleven and twelve: clicking and its rate.
                                    clicking = values.Length > 11 && values[10] == "1";
                                    if (values.Length > 11 && int.TryParse(values[11], out parsed))
                                        tapRate = Math.Max(1, Math.Min(100000000, parsed));
#endif
                                    if (int.TryParse(values[5], out parsed))
                                        emoteRate = Math.Max(1, Math.Min(100000000, parsed));
                                    if (changedDiagnosticCommand) {
                                        diagnostics.Values(LogLevel.Info, "Configuration", "applied",
                                            "running={0} featureFlags={1} emoteRate={2}; flags: collect=1 exchange=2 emote=4 insta=8 pawpass=32",
                                            running ? 1 : 0,
                                            (gifts ? 1 : 0) | (exchange ? 2 : 0) | (emoting ? 4 : 0) |
                                            (instaGift ? 8 : 0) | (pawPass ? 32 : 0),
                                            emoteRate);
                                        lastDiagnosticCommand = line;
                                    }
                                }
                                writer.WriteLine(state);
                            }
                        }
                }
#if AUTOCAT_MAC
            } catch (IOException) {
                // The menu closed while a line was on its way.
#endif
            } catch (Exception e) {
                if (!closed) {
                    diagnostics.Fault("Connection", "server.failed", e);
                    problem = "Connection: " + e.Message;
                }
            } finally {
                lock (gate) {
                    pipe = null;
                }
                running = false;
                gifts = false;
                pawPass = false;
#if AUTOCAT_MAC
                instaGift = false;
#endif
            }
            if (!closed)Thread.Sleep(250);
        }
#if AUTOCAT_MAC
        if (listener != null)listener.Close();
#endif
    }

    void OnDestroy() {
        diagnostics.Write(LogLevel.Info, "Runtime", "cleanup.started", "Closing runtime connection");
        bool clean = true;
        foreach (var o in exchangeObservations)
            diagnostics.Values(LogLevel.Warn, "Exchange", "shutdown.unverified",
                "request={0}; outcome still pending", o.Id);
        running = false;
        closed = true;
        try {
            lock (gate) {
                if (pipe != null)pipe.Dispose();
            }
#if AUTOCAT_MAC
            Wake();
#endif
        } catch (Exception e) {
            clean = false;
            diagnostics.Fault("Runtime", "cleanup.pipe.failed", e);
        }
        diagnostics.Write(clean ? LogLevel.Info : LogLevel.Warn, "Runtime",
            clean ? "cleanup.restored" : "cleanup.partial",
            clean ? "All cleanup units returned" :
            "One or more cleanup units failed; remaining units were still attempted");
        diagnostics.Write(LogLevel.Info, "Runtime", "stopped",
            "Worker destroyed; queued diagnostics drain asynchronously");
        diagnostics.Dispose();
        Entry.Removed();
    }
}

public sealed class ExchangeRunner : MonoBehaviour {
    public void Begin(IEnumerator routine, Action ended) { StartCoroutine(Finish(routine, ended)); }

    IEnumerator Finish(IEnumerator routine, Action ended) {
        try {
            yield return routine;
        } finally {
            try {
                ended();
            } catch {
            }
            UnityEngine.Object.Destroy(gameObject);
        }
    }
}

sealed class DictionaryCache {
    readonly System.Collections.Generic.Dictionary<Type, System.Collections.Generic.Dictionary<string,
        FieldInfo>> fields = new System.Collections.Generic.Dictionary<Type,
        System.Collections.Generic.Dictionary<string, FieldInfo>>();

    readonly System.Collections.Generic.Dictionary<Type, System.Collections.Generic.Dictionary<string,
        MethodInfo[]>> methods = new System.Collections.Generic.Dictionary<Type,
        System.Collections.Generic.Dictionary<string, MethodInfo[]>>();

    public FieldInfo Field(Type type, string name) {
        System.Collections.Generic.Dictionary<string, FieldInfo> entries;
        if (!fields.TryGetValue(type, out entries)) {
            entries = new System.Collections.Generic.Dictionary<string, FieldInfo>();
            fields[type] = entries;
        }
        FieldInfo f;
        if (entries.TryGetValue(name, out f))return f;
        f = type.GetField(name,
            BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance | BindingFlags.Static);
        if (f == null)throw new MissingFieldException(name);
        entries[name] = f;
        return f;
    }

    public MethodInfo Method(Type type, string name, int count) {
        System.Collections.Generic.Dictionary<string, MethodInfo[]> entries;
        if (!methods.TryGetValue(type, out entries)) {
            entries = new System.Collections.Generic.Dictionary<string, MethodInfo[]>();
            methods[type] = entries;
        }
        MethodInfo[] overloads;
        if (!entries.TryGetValue(name, out overloads)) {
            overloads = new MethodInfo[8];
            entries[name] = overloads;
        }
        if (count >= overloads.Length)throw new MissingMethodException(name);
        if (overloads[count] != null)return overloads[count];
        foreach (var m in type.GetMethods(BindingFlags.Public | BindingFlags.NonPublic |
                BindingFlags.Instance | BindingFlags.Static))
            if (m.Name == name && m.GetParameters().Length == count) {
                overloads[count] = m;
                return m;
            }
        throw new MissingMethodException(name);
    }
}
}
