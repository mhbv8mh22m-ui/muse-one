package com.museone.gateway.crypto;

import java.security.AlgorithmParameters;
import java.security.Key;
import java.security.SecureRandom;
import java.security.spec.AlgorithmParameterSpec;
import javax.crypto.BadPaddingException;
import javax.crypto.Cipher;
import javax.crypto.IllegalBlockSizeException;
import javax.crypto.NoSuchPaddingException;
import javax.crypto.ShortBufferException;
import javax.crypto.spec.IvParameterSpec;

/**
 * Android 专有的 PKCS7Padding 在标准 JVM 上不存在（JVM 只有 PKCS5，
 * 对 16 字节块来说两者字节完全一致）。TVBox 插件大量使用
 * "AES/ECB/PKCS7Padding" 这类写法，直接调用会抛
 * NoSuchAlgorithmException，源整站报错。
 *
 * 这里把 PKCS7 的变换名注册成真正的 CipherSpi，内部转给对应的
 * PKCS5 实现，语义等价。输入先缓存到 doFinal 再一次性加密，
 * 插件场景加解密的数据都很小，足够用。
 */
public abstract class Pkcs7CipherSpi extends javax.crypto.CipherSpi {

    /** 真正执行的变换名，例如 AES/ECB/PKCS5Padding。 */
    protected abstract String delegate();

    private Cipher cipher;
    private int mode;
    private Key key;
    private AlgorithmParameterSpec spec;
    private AlgorithmParameters params;
    private SecureRandom random;
    private final java.io.ByteArrayOutputStream buffer = new java.io.ByteArrayOutputStream();

    private Cipher build() throws java.security.GeneralSecurityException {
        try {
            Cipher c = Cipher.getInstance(delegate());
            if (spec != null) {
                c.init(mode, key, spec, random);
            } else if (params != null) {
                c.init(mode, key, params, random);
            } else {
                c.init(mode, key, random);
            }
            return c;
        } catch (java.security.InvalidKeyException | java.security.InvalidAlgorithmParameterException e) {
            throw e;
        }
    }

    @Override protected void engineSetMode(String m) {}
    @Override protected void engineSetPadding(String p) {}

    @Override protected void engineInit(int opmode, Key k, SecureRandom r)
            throws java.security.InvalidKeyException {
        mode = opmode; key = k; random = r; spec = null; params = null;
        buffer.reset();
        try { build(); } catch (java.security.GeneralSecurityException e) {
            throw new java.security.InvalidKeyException(String.valueOf(e));
        }
    }

    @Override protected void engineInit(int opmode, Key k, AlgorithmParameterSpec s, SecureRandom r)
            throws java.security.InvalidKeyException, java.security.InvalidAlgorithmParameterException {
        mode = opmode; key = k; random = r; spec = s; params = null;
        buffer.reset();
        try { build(); } catch (java.security.InvalidAlgorithmParameterException e) {
            throw e;
        } catch (java.security.GeneralSecurityException e) {
            throw new java.security.InvalidKeyException(String.valueOf(e));
        }
    }

    @Override protected void engineInit(int opmode, Key k, AlgorithmParameters p, SecureRandom r)
            throws java.security.InvalidKeyException, java.security.InvalidAlgorithmParameterException {
        mode = opmode; key = k; random = r; params = p; spec = null;
        buffer.reset();
        try { build(); } catch (java.security.InvalidAlgorithmParameterException e) {
            throw e;
        } catch (java.security.GeneralSecurityException e) {
            throw new java.security.InvalidKeyException(String.valueOf(e));
        }
    }

    @Override protected byte[] engineUpdate(byte[] in, int off, int len) {
        if (in != null && len > 0) buffer.write(in, off, len);
        return null;
    }

    @Override protected int engineUpdate(byte[] in, int off, int len, byte[] out, int outOff)
            throws ShortBufferException {
        engineUpdate(in, off, len);
        return 0;
    }

    @Override protected byte[] engineDoFinal(byte[] in, int off, int len)
            throws IllegalBlockSizeException, BadPaddingException {
        if (in != null && len > 0) buffer.write(in, off, len);
        byte[] data = buffer.toByteArray();
        buffer.reset();
        try {
            cipher = build();
            return cipher.doFinal(data);
        } catch (java.security.GeneralSecurityException e) {
            if (e instanceof BadPaddingException) throw (BadPaddingException) e;
            throw new IllegalBlockSizeException(String.valueOf(e));
        }
    }

    @Override protected int engineDoFinal(byte[] in, int off, int len, byte[] out, int outOff)
            throws ShortBufferException, IllegalBlockSizeException, BadPaddingException {
        byte[] r = engineDoFinal(in, off, len);
        if (out == null) return 0;
        if (outOff + r.length > out.length) throw new ShortBufferException();
        System.arraycopy(r, 0, out, outOff, r.length);
        return r.length;
    }

    @Override protected int engineGetBlockSize() { return 16; }

    @Override protected int engineGetOutputSize(int len) { return len + 16; }

    @Override protected byte[] engineGetIV() {
        try {
            Cipher c = build();
            byte[] iv = c.getIV();
            if (iv != null) return iv;
        } catch (Throwable ignored) {
        }
        if (spec instanceof IvParameterSpec) return ((IvParameterSpec) spec).getIV();
        return new byte[16];
    }

    @Override protected AlgorithmParameters engineGetParameters() { return params; }

    // ---------------------------------------------------------- 具体变换
    public static class AesEcb extends Pkcs7CipherSpi {
        protected String delegate() { return "AES/ECB/PKCS5Padding"; }
    }

    public static class AesCbc extends Pkcs7CipherSpi {
        protected String delegate() { return "AES/CBC/PKCS5Padding"; }
    }

    public static class AesCfb extends Pkcs7CipherSpi {
        protected String delegate() { return "AES/CFB/PKCS5Padding"; }
    }

    public static class AesOfb extends Pkcs7CipherSpi {
        protected String delegate() { return "AES/OFB/PKCS5Padding"; }
    }

    public static class AesCtr extends Pkcs7CipherSpi {
        protected String delegate() { return "AES/CTR/NoPadding"; }
    }

    public static class DesEdeCbc extends Pkcs7CipherSpi {
        protected String delegate() { return "DESede/CBC/PKCS5Padding"; }
    }

    public static class DesEdeEcb extends Pkcs7CipherSpi {
        protected String delegate() { return "DESede/ECB/PKCS5Padding"; }
    }

    public static class DesCbc extends Pkcs7CipherSpi {
        protected String delegate() { return "DES/CBC/PKCS5Padding"; }
    }

    public static class DesEcb extends Pkcs7CipherSpi {
        protected String delegate() { return "DES/ECB/PKCS5Padding"; }
    }
}
