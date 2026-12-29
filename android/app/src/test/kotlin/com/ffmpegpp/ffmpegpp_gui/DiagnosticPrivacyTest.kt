package com.ffmpegpp.ffmpegpp_gui

import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class DiagnosticPrivacyTest {
    @Test fun secretsAreRemovedFromRetainedDiagnostics() {
        for (label in listOf("password", "Authorization", "api_key", "access_token", "refresh-token", "令牌")) {
            val result = sanitizeDiagnosticMessage("$label=private-value")
            assertFalse(result.contains("private-value"))
        }
        assertFalse(sanitizeDiagnosticMessage("a".repeat(180)).contains("a".repeat(180)))
        assertFalse(sanitizeDiagnosticMessage("GET https://example.invalid/private?q=value").contains("example.invalid"))
    }
    @Test fun safeRequestMetadataRemainsUseful() {
        val message = "Source response host=example.invalid HTTP=403 proxy=true elapsed_ms=62 bytes=32"
        assertTrue(sanitizeDiagnosticMessage(message).contains("HTTP=403"))
        assertTrue(sanitizeDiagnosticMessage(message).contains("elapsed_ms=62"))
        assertTrue(diagnosticLevels.contains("debug"))
    }
}
