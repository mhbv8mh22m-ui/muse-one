package android.app;

import android.content.Context;
import java.io.File;
import java.util.ArrayList;
import java.util.List;

/** 宿主垫片：CatVod 插件普遍把 context 当 Application 用。 */
public class Application extends Context {
  private final List<ActivityLifecycleCallbacks> callbacks = new ArrayList<>();
  public Application() {}
  public Application(File f) { super(f); }
  public void onCreate() {}
  public void onTerminate() {}
  public Context getApplicationContext() { return this; }
  public void registerActivityLifecycleCallbacks(ActivityLifecycleCallbacks c) {
    if (c != null) callbacks.add(c);
  }
  public void unregisterActivityLifecycleCallbacks(ActivityLifecycleCallbacks c) {}

  public interface ActivityLifecycleCallbacks {
    default void onActivityCreated(Activity a, android.os.Bundle b) {}
    default void onActivityStarted(Activity a) {}
    default void onActivityResumed(Activity a) {}
    default void onActivityPaused(Activity a) {}
    default void onActivityStopped(Activity a) {}
    default void onActivitySaveInstanceState(Activity a, android.os.Bundle b) {}
    default void onActivityDestroyed(Activity a) {}
  }
}
