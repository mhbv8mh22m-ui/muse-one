package android.content.res;

import android.util.DisplayMetrics;
public class Resources { private final DisplayMetrics m=new DisplayMetrics();
  public DisplayMetrics getDisplayMetrics(){return m;}
  public String getString(int id){return "";}
  public String getString(int id, Object... args){return "";}
  public CharSequence getText(int id){return "";}
  public int getColor(int id){return 0;}
  public int getDimensionPixelSize(int id){return 0;}
  public float getDimension(int id){return 0f;}
  public AssetManager getAssets(){return new AssetManager();}
  public Theme newTheme(){return new Theme();}
  public String getResourceName(int id){return "res";}
  public static class Theme { public void applyStyle(int a, boolean b){} } }
