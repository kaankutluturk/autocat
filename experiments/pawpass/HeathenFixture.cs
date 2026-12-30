// The one Steamworks wrapper call the exchange result check makes.
namespace Heathen.SteamworksIntegration.API {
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
