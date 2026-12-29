package android.widget;

import android.content.Context;
import android.view.View;

public class TextView extends View {
  public TextView() { super(); }
  public TextView(Context c) { super(c); }
  public void setText(CharSequence t) {}
  public CharSequence getText() { return ""; }
  public void setTextSize(float s) {}
  public void setTextColor(int c) {}
  public void setGravity(int g) {}
  public void setSingleLine(boolean b) {}
  public void setEllipsize(Object e) {}
  public void setTextAppearance(Context c, int r) {}
}
