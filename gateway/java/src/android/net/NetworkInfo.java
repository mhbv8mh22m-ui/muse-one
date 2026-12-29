package android.net;

public class NetworkInfo {
  public static final int TYPE_WIFI = 1;
  public static final int TYPE_MOBILE = 0;
  public boolean isAvailable() { return true; }
  public boolean isConnected() { return true; }
  public boolean isConnectedOrConnecting() { return true; }
  public int getType() { return TYPE_WIFI; }
  public String getTypeName() { return "WIFI"; }
  public int getSubtype() { return 0; }
  public String getSubtypeName() { return ""; }
  public State getState() { return State.CONNECTED; }
  public String getExtraInfo() { return "wifi"; }
  public enum State { CONNECTED, CONNECTING, DISCONNECTED, DISCONNECTING, UNKNOWN, SUSPENDED }
}
