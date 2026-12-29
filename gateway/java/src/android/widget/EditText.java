package android.widget;

import android.content.Context;

public class EditText extends TextView {
  public EditText() { super(); }
  public EditText(Context c) { super(c); }
  public void setHint(CharSequence h) {}
  public void setInputType(int t) {}
  public String getTextString() { return ""; }
}
