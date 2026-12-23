package com.github.catvod.crawler;

public class SpiderDebug {
  public static void log(String msg){ System.err.println("[spider] "+msg); }
  public static void log(Throwable e){ System.err.println("[spider] "+e); }
  public static void log(String tag,String msg){ System.err.println("[spider] "+tag+": "+msg); }
}

