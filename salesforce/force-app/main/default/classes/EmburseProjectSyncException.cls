/**
 * Business or validation error of the Emburse project sync (CRTN-265/246). The message is safe to show to a user:
 * it never contains payloads, secrets or personal data.
 */
public class EmburseProjectSyncException extends Exception {
}
