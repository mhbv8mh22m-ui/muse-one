package android.app;
import android.content.Context;
import android.content.DialogInterface;
import android.view.View;
public class AlertDialog extends Dialog {
  protected AlertDialog(Context context) { super(context); }
  public static class Builder {
    public Builder(Context context) {}
    public Builder(Context context, int themeResId) {}
    public Builder setTitle(CharSequence title) { return this; }
    public Builder setTitle(int titleId) { return this; }
    public Builder setMessage(CharSequence message) { return this; }
    public Builder setMessage(int messageId) { return this; }
    public Builder setView(View view) { return this; }
    public Builder setCancelable(boolean cancelable) { return this; }
    public Builder setPositiveButton(CharSequence text,
        DialogInterface.OnClickListener listener) { return this; }
    public Builder setNegativeButton(CharSequence text,
        DialogInterface.OnClickListener listener) { return this; }
    public Builder setNeutralButton(CharSequence text,
        DialogInterface.OnClickListener listener) { return this; }
    public Builder setItems(CharSequence[] items,
        DialogInterface.OnClickListener listener) { return this; }
    public Builder setSingleChoiceItems(CharSequence[] items,
        int checkedItem,
        DialogInterface.OnClickListener listener) { return this; }
    public AlertDialog create() { return new AlertDialog(new Context()); }
    public AlertDialog show() { return create(); }
  }
}
