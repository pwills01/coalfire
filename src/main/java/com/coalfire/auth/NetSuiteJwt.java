package com.coalfire.auth;

import java.nio.charset.StandardCharsets;
import java.security.KeyFactory;
import java.security.PrivateKey;
import java.security.Signature;
import java.security.spec.MGF1ParameterSpec;
import java.security.spec.PKCS8EncodedKeySpec;
import java.security.spec.PSSParameterSpec;
import java.time.Instant;
import java.util.Base64;

/**
 * Builds the signed client assertion for NetSuite OAuth 2.0 Client Credentials (M2M).
 * DataWeave cannot sign, so the Java module calls {@link #sign} from sys-netsuite-get-token-subflow.
 *
 * Supported algorithms: PS256 (RSA-PSS, NetSuite recommended), RS256, ES256.
 * The private key is an unencrypted PKCS#8 key, base64 (PEM header/footer and line breaks tolerated).
 */
public final class NetSuiteJwt {

    private static final long LIFETIME_SECONDS = 30 * 60; // NetSuite caps assertion lifetime at 60 min

    private NetSuiteJwt() {
    }

    public static String sign(String clientId, String certificateId, String audience, String scope,
            String algorithm, String privateKeyPkcs8) throws Exception {
        long now = Instant.now().getEpochSecond();
        String header = "{\"alg\":\"" + esc(algorithm) + "\",\"typ\":\"JWT\",\"kid\":\"" + esc(certificateId) + "\"}";
        StringBuilder scopes = new StringBuilder();
        for (String s : scope.trim().split("[\\s,]+")) {
            if (s.isEmpty()) {
                continue;
            }
            if (scopes.length() > 0) {
                scopes.append(',');
            }
            scopes.append('"').append(esc(s)).append('"');
        }
        String payload = "{\"iss\":\"" + esc(clientId) + "\",\"scope\":[" + scopes + "],\"aud\":\"" + esc(audience)
                + "\",\"iat\":" + now + ",\"exp\":" + (now + LIFETIME_SECONDS) + "}";

        String signingInput = b64(header.getBytes(StandardCharsets.UTF_8)) + "." + b64(payload.getBytes(StandardCharsets.UTF_8));
        return signingInput + "." + b64(signature(algorithm, loadKey(algorithm, privateKeyPkcs8), signingInput));
    }

    private static byte[] signature(String algorithm, PrivateKey key, String input) throws Exception {
        byte[] data = input.getBytes(StandardCharsets.US_ASCII);
        Signature sig;
        switch (algorithm) {
            case "PS256":
                sig = Signature.getInstance("RSASSA-PSS");
                sig.setParameter(new PSSParameterSpec("SHA-256", "MGF1", MGF1ParameterSpec.SHA256, 32, 1));
                break;
            case "RS256":
                sig = Signature.getInstance("SHA256withRSA");
                break;
            case "ES256":
                sig = Signature.getInstance("SHA256withECDSA");
                break;
            default:
                throw new IllegalArgumentException("Unsupported JWT algorithm: " + algorithm + " (use PS256, RS256 or ES256)");
        }
        sig.initSign(key);
        sig.update(data);
        byte[] out = sig.sign();
        return "ES256".equals(algorithm) ? derToRaw(out, 32) : out;
    }

    private static PrivateKey loadKey(String algorithm, String pkcs8) throws Exception {
        String body = pkcs8.replaceAll("-----[A-Z ]+-----", "").replaceAll("\\s", "");
        PKCS8EncodedKeySpec spec = new PKCS8EncodedKeySpec(Base64.getDecoder().decode(body));
        return KeyFactory.getInstance("ES256".equals(algorithm) ? "EC" : "RSA").generatePrivate(spec);
    }

    /** JWS wants ECDSA as fixed-width R||S; the JDK returns an ASN.1 DER SEQUENCE of two INTEGERs. */
    private static byte[] derToRaw(byte[] der, int size) {
        int offset = (der[1] & 0xff) > 0x80 ? 3 : 2;
        int rLen = der[offset + 1] & 0xff;
        int rPos = offset + 2;
        int sLen = der[rPos + rLen + 1] & 0xff;
        int sPos = rPos + rLen + 2;
        byte[] raw = new byte[size * 2];
        copyUnsigned(der, rPos, rLen, raw, 0, size);
        copyUnsigned(der, sPos, sLen, raw, size, size);
        return raw;
    }

    private static void copyUnsigned(byte[] src, int pos, int len, byte[] dst, int dstPos, int size) {
        while (len > size && src[pos] == 0) {
            pos++;
            len--;
        }
        System.arraycopy(src, pos, dst, dstPos + size - len, len);
    }

    private static String b64(byte[] bytes) {
        return Base64.getUrlEncoder().withoutPadding().encodeToString(bytes);
    }

    private static String esc(String s) {
        return s.replace("\\", "\\\\").replace("\"", "\\\"");
    }
}
