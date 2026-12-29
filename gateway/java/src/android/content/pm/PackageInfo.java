package android.content.pm;

public class PackageInfo {
  public String packageName = "com.museone.gateway";
  public String versionName = "1.0";
  public int versionCode = 1;
  public ApplicationInfo applicationInfo = new ApplicationInfo();
  public Signature[] signatures = new Signature[]{
      new Signature(new byte[]{0x30, (byte) 0x82, 0x01, 0x2d, 0x30, (byte) 0x82, 0x01, (byte) 0xd4})
  };
}
