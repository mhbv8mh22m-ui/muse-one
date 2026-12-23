package android.content;

import java.util.*;
public class Intent {
  public static final String ACTION_VIEW="android.intent.action.VIEW";
  private String action; private android.net.Uri data;
  private final HashMap<String,Object> extras=new HashMap<>();
  public Intent(){} public Intent(String a){action=a;}
  public Intent setAction(String a){action=a;return this;}
  public String getAction(){return action;}
  public Intent setData(android.net.Uri u){data=u;return this;}
  public android.net.Uri getData(){return data;}
  public Intent putExtra(String k,Object v){extras.put(k,v);return this;}
  public Object getExtra(String k){return extras.get(k);}
  public String getStringExtra(String k){Object v=extras.get(k);return v==null?null:v.toString();}
  public Intent addFlags(int f){return this;} public Intent setFlags(int f){return this;}
  public Intent setClassName(String p,String c){return this;}
  public Intent setPackage(String p){return this;}
}

