package android.view;

import android.content.Context;
public class View {
  public static final int VISIBLE = 0;
  public static final int INVISIBLE = 4;
  public static final int GONE = 8;
  public View(){}
  public View(Context c){}
  public void setVisibility(int v){} public int getVisibility(){return VISIBLE;}
  public void setId(int id){} public int getId(){return 0;}
  public void setTag(Object o){} public Object getTag(){return null;}
  public void setLayoutParams(ViewGroup.LayoutParams p){}
  public ViewGroup.LayoutParams getLayoutParams(){return null;}
  public void setBackgroundColor(int c){}
  public void setBackground(android.graphics.drawable.Drawable d){}
  public void setPadding(int l,int t,int r,int b){}
  public void setOnClickListener(OnClickListener l){}
  public void setOnLongClickListener(OnLongClickListener l){}
  public void setOnTouchListener(OnTouchListener l){}
  public Context getContext(){return null;}
  public void post(Runnable r){}
  public void invalidate(){}
  public void requestLayout(){}
  public void setAlpha(float a){}
  public void setEnabled(boolean b){}
  public boolean isEnabled(){return true;}
  public void setFocusable(boolean b){}
  public void setFocusableInTouchMode(boolean b){}
  public void setClickable(boolean b){}
  public void setSelected(boolean b){}
  public void setScaleX(float f){} public void setScaleY(float f){}
  public void setTranslationX(float f){} public void setTranslationY(float f){}
  public void bringToFront(){}
  public interface OnClickListener { void onClick(View v); }
  public interface OnLongClickListener { boolean onLongClick(View v); }
  public interface OnTouchListener { boolean onTouch(View v, android.view.MotionEvent e); }
}
