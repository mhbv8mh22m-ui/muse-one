package android.os;

public class Handler {
  public Handler(){} public Handler(Looper l){}
  public boolean post(Runnable r){r.run();return true;}
  public boolean postDelayed(Runnable r,long d){
    new Thread(()->{try{Thread.sleep(d);}catch(Exception ignored){}r.run();}).start();return true;}
  public boolean sendMessage(Message m){return true;}
  public void removeCallbacks(Runnable r){}
}

