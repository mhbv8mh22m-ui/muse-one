package android.net;

public class ConnectivityManager {
  public static final String CONNECTIVITY_ACTION = "android.net.conn.CONNECTIVITY_CHANGE";
  private final NetworkInfo info = new NetworkInfo();
  public NetworkInfo getActiveNetworkInfo() { return info; }
  public NetworkInfo[] getAllNetworkInfo() { return new NetworkInfo[]{info}; }
  public NetworkInfo getNetworkInfo(int type) { return info; }
  public boolean isActiveNetworkMetered() { return false; }
  public int getActiveNetworkType() { return NetworkInfo.TYPE_WIFI; }
}
