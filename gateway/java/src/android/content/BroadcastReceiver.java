package android.content;

/**
 * 广播接收器垫片。
 *
 * 插件里常见写法：注册一个接收器去听「网络变化 / 开机完成」，
 * 纯 JVM 里根本没有这个类，类加载阶段就直接
 * NoClassDefFoundError，整个插件当场 502（实测「网盘·应用」
 * 这个源就是这么挂的）。这里给个空实现：注册、反注册都
 * 当成功，回调永不触发——插件不受影响，照样出片。
 */
public class BroadcastReceiver {
  public BroadcastReceiver() {}

  public void onReceive(Context context, Intent intent) {}

  /** 7.0+ 才有的重载，插件里常带，一并补上。 */
  public void onReceive(Context context, Intent intent, int flags) {}

  public void setResultCode(int code) {}
  public int getResultCode() { return 0; }
  public void setResultData(String data) {}
  public void abortBroadcast() {}
  public boolean isOrderedBroadcast() { return false; }
}
