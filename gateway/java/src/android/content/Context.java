package android.content;

import android.content.pm.*; import android.content.res.*; import java.io.*; import java.util.*;
public class Context {
  public static final int MODE_PRIVATE=0;
  private final File sandbox;
  private final Map<String,SharedPreferences> prefs=new HashMap<>();
  public Context(){ this(new File(System.getProperty("user.dir"))); }
  public Context(File sandbox){ this.sandbox=sandbox; }
  public Context getApplicationContext(){return this;}
  public String getPackageName(){return "com.museone.gateway";}
  public File getFilesDir(){File f=new File(sandbox,"files");f.mkdirs();return f;}
  public File getCacheDir(){File f=new File(sandbox,"cache");f.mkdirs();return f;}
  public File getExternalCacheDir(){return getCacheDir();}
  public File getExternalFilesDir(String t){return getFilesDir();}
  public File getDir(String n,int m){File f=new File(sandbox,n);f.mkdirs();return f;}
  public SharedPreferences getSharedPreferences(String name,int mode){
    return prefs.computeIfAbsent(name,n->new Prefs(new File(getFilesDir(),n+".properties")));}
  public Resources getResources(){return new Resources();}
  public AssetManager getAssets(){return new AssetManager();}
  public PackageManager getPackageManager(){return new PackageManager();}
  public ApplicationInfo getApplicationInfo(){return new ApplicationInfo();}
  public ContentResolver getContentResolver(){return new ContentResolver();}
  public Object getSystemService(String n){
    if (n == null) return null;
    switch (n) {
      case "connectivity": return new android.net.ConnectivityManager();
      case "wifi": return new android.net.wifi.WifiManager();
      case "phone": return new android.telephony.TelephonyManager();
      default: return null;
    }
  }
  public static final int PERMISSION_GRANTED=0;
  public static final int PERMISSION_DENIED=-1;
  public int checkCallingOrSelfPermission(String p){return PERMISSION_GRANTED;}
  public int checkPermission(String p,int pid,int uid){return PERMISSION_GRANTED;}
  public int checkSelfPermission(String p){return PERMISSION_GRANTED;}
  public android.os.Looper getMainLooper(){return null;}
  public android.os.Looper getLooper(){return null;}
  public ClassLoader getClassLoader(){return Context.class.getClassLoader();}
  public android.content.res.Resources.Theme getTheme(){return new android.content.res.Resources().newTheme();}
  public void sendBroadcast(Intent i){}
  public android.content.Intent registerReceiver(Object r, android.content.IntentFilter f){return null;}
  public void unregisterReceiver(Object r){}
  public String getPackageCodePath(){return "";}
  public String getPackageResourcePath(){return "";}
  public Context createPackageContext(String n,int f){return this;}
  public void startActivity(Intent i){}
  public String getString(int id){return "";}
  static class Prefs implements SharedPreferences {
    private final File file; private final Properties props=new Properties();
    Prefs(File f){file=f;try(FileInputStream in=new FileInputStream(f)){props.load(in);}catch(Exception ignored){}}
    private void save(){try(FileOutputStream o=new FileOutputStream(file)){props.store(o,"");}catch(Exception ignored){}}
    public String getString(String k,String d){return props.getProperty(k,d);}
    public int getInt(String k,int d){try{return Integer.parseInt(props.getProperty(k));}catch(Exception e){return d;}}
    public long getLong(String k,long d){try{return Long.parseLong(props.getProperty(k));}catch(Exception e){return d;}}
    public boolean getBoolean(String k,boolean d){String v=props.getProperty(k);return v==null?d:Boolean.parseBoolean(v);}
    public float getFloat(String k,float d){try{return Float.parseFloat(props.getProperty(k));}catch(Exception e){return d;}}
    public Set<String> getStringSet(String k,Set<String> d){return d;}
    public boolean contains(String k){return props.containsKey(k);}
    public Map<String,?> getAll(){Map<String,Object> m=new HashMap<>(); for(String k:props.stringPropertyNames())m.put(k,props.getProperty(k)); return m;}
    public Editor edit(){return new Editor(){
      public Editor putString(String k,String v){if(v==null)props.remove(k);else props.setProperty(k,v);return this;}
      public Editor putInt(String k,int v){props.setProperty(k,""+v);return this;}
      public Editor putLong(String k,long v){props.setProperty(k,""+v);return this;}
      public Editor putBoolean(String k,boolean v){props.setProperty(k,""+v);return this;}
      public Editor putFloat(String k,float v){props.setProperty(k,""+v);return this;}
      public Editor putStringSet(String k,Set<String> v){return this;}
      public Editor remove(String k){props.remove(k);return this;}
      public Editor clear(){props.clear();return this;}
      public boolean commit(){save();return true;} public void apply(){save();}};}
  }
}
