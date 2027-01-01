// Checks, without starting the game, that an installed Bongo Cat still has every member the component uses.
using System;
using System.IO;
using System.Reflection;
using System.Runtime.Loader;

static class Compat {
    const BindingFlags Any = BindingFlags.Public | BindingFlags.NonPublic | BindingFlags.Instance |
        BindingFlags.Static;
    static int failed;

    static void Report(bool ok, string text) {
        Console.WriteLine((ok ? "PASS " : "FAIL ") + text);
        if (!ok)failed++;
    }

    static Type Find(Assembly assembly, string name) {
        var type = assembly.GetType(name, false);
        if (type == null)Report(false, "type " + name);
        return type;
    }

    // Returns the field's type, so a caller can go on to check that type.
    static Type Field(Type owner, string name, string expected = null) {
        if (owner == null)return null;
        var field = owner.GetField(name, Any);
        Report(field != null && (expected == null || field.FieldType.Name == expected),
            owner.Name + "." + name + (field == null ? "" : " : " + field.FieldType.Name));
        return field == null ? null : field.FieldType;
    }

    static void Method(Type owner, string name, int parameters, string expected = null) {
        if (owner == null)return;
        MethodInfo found = null;
        int matches = 0;
        foreach (var method in owner.GetMethods(Any)) {
            if (method.Name != name || method.GetParameters().Length != parameters)continue;
            if (found == null)found = method;
            matches++;
        }
        string detail = matches > 1 ? " ambiguous" : found == null ? "" : " : " + found.ReturnType.Name;
        Report(matches == 1 && (expected == null || found.ReturnType.Name == expected),
            owner.Name + "." + name + "/" + parameters + detail);
    }

    static void Input(Assembly game) {
        var hook = Find(game, "BongoCat.OSSpecific.GlobalKeyHook");
        Field(hook, "Instance");
        Field(hook, "OnKeyPressed", "Action`1");
        var ipc = Find(game, "BongoCat.TapTapLootIntegration.Ipc");
        Field(ipc, "Instance");
        Field(ipc, "_taps", "Int32");
        var pets = Find(game, "BongoCat.Pets");
        Field(pets, "Instance");
        Field(pets, "_init", "Boolean");
        var totals = Field(pets, "_totals", "TapTotals");
        Field(totals, "Gained", "Int32");
        Field(totals, "Lifetime", "Int32");
        Field(totals, "Spent", "Int32");
    }

    static void Emotes(Assembly game) {
        var donut = Find(game, "EmoteDonut");
        Field(donut, "Instance");
        Field(donut, "_entries", "List`1");
        Method(donut, "RearrangeEmotes", 0);
        var entry = Find(game, "EmoteDonutEntry");
        Field(entry, "_emoteSpawner");
        Method(entry, "SpawnEmoteParticle", 0);
        var item = Field(entry, "SteamItem");
        Field(item, "OnItemUpdated");
        Method(item, "get_IsConsumable", 0, "Boolean");
        Method(item, "get_Id", 0, "Int32");
        Method(Field(item, "RuntimeData"), "GetTotalQuantity", 0, "Int64");
        Method(Field(Find(game, "SteamTools.Game+Stats"), "EmotesUsed"), "IntValue", 0, "Int32");
    }

    static void Gifts(Assembly game) {
        var shop = Find(game, "BongoCat.Shop");
        Field(shop, "NormalShop");
        Field(shop, "EmoteShop");
        Field(shop, "StockRefreshTimeLeft", "Int32");
        Field(shop, "_openingChest", "Boolean");
        Method(shop, "get_CanGetChest", 0, "Boolean");
        var shopItem = Field(shop, "_shopItem");
        Field(shopItem, "_waitingForServer", "Boolean");
        Method(shopItem, "Buy", 0);
        Field(Find(game, "Steam.ChestExchanger"), "IsExchanging", "Boolean");
        var inventory = Find(game, "SteamTools.Game+Inventory");
        Method(Field(inventory, "Chest_Token"), "GetTotalQuantity", 0, "Int64");
        Method(Field(inventory, "Emote_Chest_Token"), "GetTotalQuantity", 0, "Int64");
    }

    static void Exchanges(Assembly game, string managed) {
        var exchange = Find(game, "BongoCat.ItemExchange");
        Field(exchange, "Instance");
        Field(exchange, "_possibleExchanges", "Int32");
        Field(exchange, "_isExchanging", "Boolean");
        var slots = Field(exchange, "_exchangeSlots", "List`1");
        if (slots != null) {
            var slot = slots.GetGenericArguments()[0];
            Field(slot, "ItemSlotted");
            Field(slot, "_slottedAmount", "Int64");
        }
        Method(exchange, "TryGetFillableQuality", 2, "Boolean");
        Method(exchange, "GetDuplicateItems", 1, "List`1");
        Method(exchange, "SlotItem", 2);
        Method(exchange, "UnslotAllItems", 0);
        Method(exchange, "get_HasItemsSlotted", 0, "Boolean");
        Method(exchange, "ExchangeRoutine", 2, "IEnumerator");
        var item = Find(game, "BongoCat.SteamItemRuntime");
        var group = Field(item, "ExchangeGroup", "ExchangeGroup");
        Report(group != null && Enum.IsDefined(group, "Cosmetics") && Enum.IsDefined(group, "Emotes"),
            "ExchangeGroup has Cosmetics and Emotes");
        Field(item, "QualityCategory", "QualityCategory");
        Field(item, "CurrentlyInTrash", "Int64");
        var toggle = Field(exchange, "_excludeEventItems", "PlayerPrefsToggle");
        Field(toggle, "_playerPrefsKey", "String");
        Field(toggle, "_defaultValue", "Boolean");
        Field(toggle, "_value", "Boolean");
        var cat = Find(game, "BongoCat.CatInventory");
        Field(cat, "Instance");
        Field(cat, "Items");
        var steam = AssemblyLoadContext.Default.LoadFromAssemblyPath(
            Path.Combine(managed, "Heathen.Steamworks.dll"));
        var stats = steam.GetType("Heathen.SteamworksIntegration.API.StatsAndAchievements+Client", false);
        var signature = new[] {typeof(string), typeof(int).MakeByRefType()};
        Report(stats != null && stats.GetMethod("GetStat", BindingFlags.Public | BindingFlags.Static, null,
            signature, null) != null, "StatsAndAchievements.Client.GetStat(string, out int)");
    }

    // The component's own resolver, run against the real game types.
    static void PawPass(Assembly game, Assembly component) {
        var type = component.GetType("AutocatBridge.PawPassClaim", true);
        var claim = type.GetConstructors(Any)[0].Invoke(new object[] {game});
        type.GetMethod("Resolve", Any).Invoke(claim, null);
        Report((int)type.GetField("resolved", Any).GetValue(claim) == 1, "PawPass members");
    }

    static int Grant(MethodInfo method, ref double fraction, double seconds, int rate, long budget) {
        var arguments = new object[] {fraction, seconds, rate, budget};
        int count = (int)method.Invoke(null, arguments);
        fraction = (double)arguments[0];
        return count;
    }

    static void TapPacing(Assembly component) {
        var method = component.GetType("AutocatBridge.Worker", true).GetMethod("TapGrant", Any);
        double fraction = 0;
        int total = 0;
        for (int i = 0; i < 150; i++)total += Grant(method, ref fraction, 1 / 15.0, 7, long.MaxValue);
        Report(total == 69 || total == 70, "tap rate 7/s over 10 s at 15 fps = " + total);
        fraction = 0;
        Report(Grant(method, ref fraction, 30, 200, long.MaxValue) == 50, "a long stall is capped");
        fraction = 0;
        bool limited = Grant(method, ref fraction, 0.1, 200, 3) == 3;
        fraction = 0;
        Report(limited && Grant(method, ref fraction, 0.1, 200, -5) == 0, "counter ceiling respected");
    }

    static int Main(string[] args) {
        string managed = args[0];
        AssemblyLoadContext.Default.Resolving += (context, name) => {
            string path = Path.Combine(managed, name.Name + ".dll");
            return File.Exists(path) ? context.LoadFromAssemblyPath(path) : null;
        };
        var game = AssemblyLoadContext.Default.LoadFromAssemblyPath(
            Path.Combine(managed, "Assembly-CSharp.dll"));
        var component = AssemblyLoadContext.Default.LoadFromAssemblyPath(Path.GetFullPath(args[1]));
        Input(game);
        Emotes(game);
        Gifts(game);
        Exchanges(game, managed);
        PawPass(game, component);
        if (args.Length != 3 || args[2] != "--windows")TapPacing(component);
        Console.WriteLine(failed == 0 ? "ALL PASS" : failed + " FAILED");
        return failed == 0 ? 0 : 1;
    }
}
