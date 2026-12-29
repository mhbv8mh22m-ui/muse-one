package android.content.pm;

/** 宿主垫片：插件普遍会读包签名做校验/日志，这里给一个稳定的假签名，保证不崩。 */
public class Signature {
  private final byte[] bytes;
  public Signature(byte[] b) { bytes = b; }
  public byte[] toByteArray() { bytes.getClass(); return bytes; }
  public int hashCode() { return 0x6d757365; }
  public boolean equals(Object o) { return o instanceof Signature; }
  public String toCharsString() { return "3082012d308201d4a0030201"; }
}
