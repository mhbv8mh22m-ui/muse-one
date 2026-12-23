package android.content.pm;

public class PackageManager {
  public PackageInfo getPackageInfo(String p,int f){return new PackageInfo();}
  public ApplicationInfo getApplicationInfo(String p,int f){return new ApplicationInfo();}
  public CharSequence getApplicationLabel(ApplicationInfo i){return "Muse One";}
}

