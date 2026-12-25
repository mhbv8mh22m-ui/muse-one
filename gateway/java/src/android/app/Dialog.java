package android.app;
import android.content.Context;
import android.view.View;
import android.view.Window;
public class Dialog {
  public Dialog(Context context) {}
  public Dialog(Context context, int theme) {}
  public void show() {}
  public void dismiss() {}
  public void cancel() {}
  public boolean isShowing() { return false; }
  public void setContentView(View view) {}
  public void setContentView(int layoutResID) {}
  public Window getWindow() { return new Window(); }
  public void setCancelable(boolean flag) {}
  public void setCanceledOnTouchOutside(boolean cancel) {}
  public Context getContext() { return new Context(); }
}
