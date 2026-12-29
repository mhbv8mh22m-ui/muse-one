package android.net.wifi;

public class WifiManager {
  public boolean isWifiEnabled() { return true; }
  public int getWifiState() { return 3; }
  public WifiInfo getConnectionInfo() { return new WifiInfo(); }
  public static class WifiInfo {
    public String getSSID() { return "\"muse\""; }
    public String getBSSID() { return "00:00:00:00:00:00"; }
    public int getIpAddress() { return 0; }
  }
}
