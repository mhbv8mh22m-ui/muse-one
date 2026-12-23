package android.text;

public class Html { public static CharSequence fromHtml(String s){
  return s==null?"":s.replaceAll("<[^>]+>",""); } }

