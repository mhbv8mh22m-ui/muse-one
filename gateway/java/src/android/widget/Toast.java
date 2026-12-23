package android.widget;

import android.content.Context;
public class Toast { public static final int LENGTH_SHORT=0,LENGTH_LONG=1;
  public static Toast makeText(Context c,CharSequence t,int d){
    System.err.println("[toast] "+t); return new Toast();}
  public void show(){} }

