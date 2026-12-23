package android.text;

import java.util.*;
public class TextUtils {
  public static boolean isEmpty(CharSequence s){return s==null||s.length()==0;}
  public static boolean equals(CharSequence a,CharSequence b){
    if(a==b)return true; if(a==null||b==null||a.length()!=b.length())return false;
    return a.toString().equals(b.toString());}
  public static String join(CharSequence d,Iterable<?> parts){
    StringBuilder sb=new StringBuilder(); boolean first=true;
    for(Object p:parts){if(!first)sb.append(d);first=false;sb.append(p);} return sb.toString();}
  public static String[] split(String text,String expr){return text.split(expr);}
  public static boolean isDigitsOnly(CharSequence s){
    if(s==null)return false; for(int i=0;i<s.length();i++)if(!Character.isDigit(s.charAt(i)))return false; return true;}
}

