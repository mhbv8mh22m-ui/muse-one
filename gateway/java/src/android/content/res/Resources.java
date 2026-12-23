package android.content.res;

import android.util.DisplayMetrics;
public class Resources { private final DisplayMetrics m=new DisplayMetrics();
  public DisplayMetrics getDisplayMetrics(){return m;}
  public String getString(int id){return "";} public AssetManager getAssets(){return new AssetManager();} }

