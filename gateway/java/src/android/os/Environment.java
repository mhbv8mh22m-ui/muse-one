package android.os;

import java.io.File;
public class Environment {
  public static File getExternalStorageDirectory(){return new File(System.getProperty("user.dir"));}
  public static String getExternalStorageState(){return "mounted";}
  public static final String MEDIA_MOUNTED="mounted";
}

