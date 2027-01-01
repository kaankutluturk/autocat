using System.Collections.Generic;
namespace Heathen.SteamworksIntegration.API {
public static class Inventory {
    public static class Client {
        public static HashSet<int> _mFullInventoryResults = new HashSet<int>();
    }
}
public static class StatsAndAchievements {
    public static class Client {
        public static int Exchanges;

        public static bool GetStat(string name, out int value) {
            value = name == "Exchanges" ? Exchanges : 0;
            return name == "Exchanges";
        }
    }
}
}
