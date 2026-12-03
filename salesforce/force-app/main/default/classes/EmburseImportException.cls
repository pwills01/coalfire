/**
 * Business or validation error of the Emburse import (CRTN-234/245). The message is safe to show to a user:
 * it never contains payloads, secrets or personal data.
 */
public class EmburseImportException extends Exception {
}
