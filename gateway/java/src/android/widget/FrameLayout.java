package android.widget;

import android.content.Context;
import android.view.ViewGroup;

public class FrameLayout extends ViewGroup {
  public static final int VERTICAL = 1;
  public static final int HORIZONTAL = 0;
  public FrameLayout() { super(); }
  public FrameLayout(Context c) { super(c); }
  public FrameLayout(Context c, android.util.AttributeSet a) { super(c); }
  public void setOrientation(int o) {}
  public void setGravity(int g) {}
  public void setWeightSum(float w) {}
  public void setHorizontalGravity(int g) {}
  public void setVerticalGravity(int g) {}

  public static class LayoutParams extends android.view.ViewGroup.MarginLayoutParams {
    public float weight = 0f;
    public int gravity = 0;
    public LayoutParams(int w, int h) { super(w, h); }
    public LayoutParams(android.view.ViewGroup.LayoutParams p) { super(p); }
  }
}
