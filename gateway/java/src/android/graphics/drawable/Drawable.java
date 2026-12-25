package android.graphics.drawable;
import android.graphics.Canvas;
import android.graphics.ColorFilter;
import android.graphics.Rect;
public abstract class Drawable {
  public abstract void draw(Canvas canvas);
  public void setAlpha(int alpha) {}
  public void setColorFilter(ColorFilter colorFilter) {}
  public int getOpacity() { return 0; }
  public void setBounds(int left, int top, int right, int bottom) {}
  public void setBounds(Rect bounds) {}
  public Rect getBounds() { return new Rect(); }
  public int getIntrinsicWidth() { return -1; }
  public int getIntrinsicHeight() { return -1; }
}
