package android.util;

public class Base64 {
  public static final int DEFAULT=0,NO_WRAP=2,URL_SAFE=8;
  public static String encodeToString(byte[] in,int f){
    java.util.Base64.Encoder e=(f&URL_SAFE)!=0?java.util.Base64.getUrlEncoder()
      :java.util.Base64.getMimeEncoder();
    return e.encodeToString(in);}
  public static byte[] encode(byte[] in,int f){return encodeToString(in,f).getBytes();}
  public static byte[] decode(String s,int f){
    String clean=s.replaceAll("\\s","");
    try{return java.util.Base64.getDecoder().decode(clean);}
    catch(Exception e){return java.util.Base64.getUrlDecoder().decode(clean);}}
  public static byte[] decode(byte[] in,int f){return decode(new String(in),f);}
}

