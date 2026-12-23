package android.app;

import android.content.*; import android.os.Bundle; import android.view.Window;
import java.io.File;
public class Activity extends Context {
  public Activity(){} public Activity(File f){super(f);}
  protected void onCreate(Bundle b){}
  public void runOnUiThread(Runnable r){r.run();}
  public Window getWindow(){return new Window();}
  public void finish(){} public boolean isFinishing(){return false;}
  public Intent getIntent(){return new Intent();}
}

