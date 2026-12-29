package android.view;

import android.content.Context;

/** 宿主垫片：插件里常见的容器视图，只提供签名，不做真实绘制。 */
public class ViewGroup extends View {
  public ViewGroup() { super(); }
  public ViewGroup(Context c) { super(c); }

  public void addView(View v) {}
  public void addView(View v, int index) {}
  public void addView(View v, LayoutParams p) {}
  public void removeView(View v) {}
  public void removeAllViews() {}
  public int getChildCount() { return 0; }
  public View getChildAt(int i) { return null; }
  public void setLayoutParams(LayoutParams p) {}
  public LayoutParams getLayoutParams() { return new LayoutParams(0, 0); }
  public void requestLayout() {}
  public void setPadding(int l, int t, int r, int b) {}
  public void setClipToPadding(boolean b) {}
  public void setDescendantFocusability(int v) {}
  public void setOnHierarchyChangeListener(OnHierarchyChangeListener l) {}
  public void setBackground(android.graphics.drawable.Drawable d) {}
  public void setBackgroundColor(int color) {}
  public void bringChildToFront(View v) {}
  public void setFocusable(boolean b) {}
  public void setFocusableInTouchMode(boolean b) {}
  public void setClickable(boolean b) {}

  public interface OnHierarchyChangeListener {
    void onChildViewAdded(View parent, View child);
    void onChildViewRemoved(View parent, View child);
  }

  public static class LayoutParams {
    public static final int MATCH_PARENT = -1;
    public static final int WRAP_CONTENT = -2;
    public static final int FILL_PARENT = -1;
    public int width;
    public int height;
    public LayoutParams(int w, int h) { width = w; height = h; }
    public LayoutParams(LayoutParams p) { if (p != null) { width = p.width; height = p.height; } }
  }

  public static class MarginLayoutParams extends LayoutParams {
    public int leftMargin, topMargin, rightMargin, bottomMargin;
    public MarginLayoutParams(int w, int h) { super(w, h); }
    public MarginLayoutParams(LayoutParams p) { super(p); }
    public void setMargins(int l, int t, int r, int b) {
      leftMargin = l; topMargin = t; rightMargin = r; bottomMargin = b;
    }
    public void setMarginStart(int s) {}
    public void setMarginEnd(int e) {}
  }
}
