"""Read-only Keychain/TLS source checks. No builds, Keychain access, or connections."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / "Horos/Sources"
HEADER = (SOURCES / "DDKeychain.h").read_text()
KEYCHAIN = (SOURCES / "DDKeychain.m").read_text()
TLS = (SOURCES / "DICOMTLS.m").read_text()
TLS_HEADER = (SOURCES / "DICOMTLS.h").read_text()
PREFERENCES = (
    ROOT / "Preference Panes/OSIListenerPreferencePane/OSIListenerPreferencePanePref.mm",
    ROOT / "Preference Panes/OSILocationsPreferencePane/OSILocationsPreferencePanePref.m",
)


def declaration(source, marker):
    start = source.index(marker)
    opening = source.index("{", start)
    depth = 1
    end = opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


class KeychainTLSCleanupTests(unittest.TestCase):
    def test_retired_security_apis_have_no_remaining_owned_callers(self):
        obsolete = re.compile(
            r"\b(?:CSSM\w*|cssmPerror|SecKeychain\w*|SecPolicySearch\w*|"
            r"SecIdentityCopyPreference|SecIdentitySetPreference|SecTrustEvaluate|"
            r"SecTrustGetResult|SecCertificateGetSubject|SecCertificateGetIssuer|"
            r"SSLSecPolicyCopy|stringForSecKeychainAttrType)\b"
        )
        for directory in (SOURCES, ROOT / "Preference Panes", ROOT / "Nitrogen/Sources"):
            for path in directory.rglob("*"):
                if path.suffix in (".h", ".m", ".mm", ".swift"):
                    self.assertNotRegex(path.read_text(errors="replace"), obsolete, str(path))
        self.assertNotIn('ignored "-Wdeprecated-declarations"', KEYCHAIN)
        self.assertNotIn("#pragma clang diagnostic pop", KEYCHAIN)

    def test_saved_identity_names_and_unrestricted_preference_lookup_are_retained(self):
        lookup = declaration(KEYCHAIN, "+ (SecIdentityRef)KeychainAccessPreferredIdentityForName:")
        setter = declaration(KEYCHAIN, "+ (void)KeychainAccessSetPreferredIdentity:")
        self.assertIn("SecIdentityCopyPreferred((CFStringRef)name, NULL, NULL)", lookup)
        self.assertIn("SecIdentitySetPreferred(identity, (CFStringRef)name, NULL)", setter)
        self.assertNotIn("keyUse:", HEADER + KEYCHAIN)
        self.assertNotRegex(lookup + setter, r"SecItemDelete|SecItemAdd")
        for label in ("com.osirixviewer.dicomtlsclient", "com.osirixviewer.dicomtlsserver"):
            self.assertIn('@"' + label + '"', TLS_HEADER)
        labels = declaration(KEYCHAIN, "+ (SecIdentityRef)identityForLabel:")
        self.assertIn("[self KeychainAccessPreferredIdentityForName:label]", labels)

    def test_both_certificate_choosers_use_the_updated_selector(self):
        self.assertIn("KeychainAccessSetPreferredIdentity:(SecIdentityRef)identity forName:(NSString*)name;", HEADER)
        for path in PREFERENCES:
            source = path.read_text()
            self.assertIn("[DDKeychain KeychainAccessCertificatesList]", source)
            self.assertIn("runModalForIdentities:certificates", source)
            self.assertIn("[DDKeychain KeychainAccessSetPreferredIdentity:identity forName:", source)
            self.assertNotIn("keyUse:", source)

    def test_identity_query_uses_modern_search_and_reads_visibility_from_attributes(self):
        listing = declaration(KEYCHAIN, "+ (NSArray *)KeychainAccessCertificatesList")
        for item in ("kSecClassIdentity", "kSecMatchLimitAll", "kSecReturnAttributes", "kSecReturnRef",
                     "SecItemCopyMatching", "errSecItemNotFound", "CFArrayGetTypeID()"):
            self.assertIn(item, listing)
        self.assertIn("[attributes objectForKey:(id)kSecAttrIsInvisible]", listing)
        self.assertIn("CFGetTypeID(identity) != SecIdentityGetTypeID()", listing)
        self.assertIn("SecCertificateRef certificate = NULL", listing)
        self.assertNotIn("goto", listing)
        self.assertIn("CFRelease(matches)", listing)

    def test_identity_filter_preserves_digital_signature_or_unspecified_usage(self):
        listing = declaration(KEYCHAIN, "+ (NSArray *)KeychainAccessCertificatesList")
        self.assertIn("SecCertificateCopyValues(certificate, (CFArrayRef)@[(id)kSecOIDKeyUsage], &error)", listing)
        self.assertIn("kSecPropertyKeyValue", listing)
        self.assertIn("respondsToSelector:@selector(unsignedIntegerValue)", listing)
        self.assertIn("if (!flags || (flags & 1))", listing)
        self.assertIn("[found addObject:(id)identity]", listing)
        self.assertIn("CFRelease(values)", listing)
        self.assertIn("CFRelease(error)", listing)

    def test_certificate_names_handle_missing_common_names_and_unknown_errors(self):
        name = declaration(KEYCHAIN, "+ (NSString*)KeychainAccessCertificateCommonNameForIdentity:")
        self.assertIn("SecCertificateCopyCommonName(certificate, &commonName)", name)
        self.assertIn("SecCertificateCopySubjectSummary(certificate)", name)
        self.assertIn("commonName ?", name)
        wrapper = declaration(KEYCHAIN, "+ (NSString*)certificateNameForLabel:")
        self.assertNotIn("stringWithString:", wrapper)
        error = declaration(KEYCHAIN, "+ (NSString *)stringForError:")
        self.assertLess(error.index("if (!msg)"), error.index("stringWithString:"))

    def test_icon_uses_normalized_names_only_as_a_display_heuristic(self):
        icon = declaration(KEYCHAIN, "+ (NSImage*)KeychainAccessCertificateIconForIdentity:")
        for function in ("SecCertificateCopyNormalizedSubjectSequence(certificate)",
                         "SecCertificateCopyNormalizedIssuerSequence(certificate)"):
            self.assertIn(function, icon)
        self.assertIn("subject && issuer && CFEqual(subject, issuer)", icon)
        for resource in ("subject", "issuer", "certificate"):
            self.assertIn(f"CFRelease({resource})", icon)
        self.assertIn('@"CertSmallRoot.tif" : @"CertSmallStd.tif"', icon)
        self.assertNotIn("SecTrust", icon)

    def test_inspector_builds_a_modern_chain_without_granting_peer_trust(self):
        chain = declaration(KEYCHAIN, "+ (NSArray*)KeychainAccessCertificateChainForIdentity:")
        self.assertIn("SecPolicyCreateSSL(YES, NULL)", chain)
        self.assertLess(chain.index("SecTrustEvaluateWithError(trust, &error)"),
                        chain.index("SecTrustCopyCertificateChain(trust)"))
        self.assertIn("NSArray *result = @[(id)certificate]", chain)
        self.assertIn("CFArrayGetCount(chain) > 0", chain)
        self.assertNotRegex(chain, r"SecTrustSetAnchor|SecTrustSetExceptions|SecTrustSettingsSetTrustSettings")
        for resource in ("chain", "error", "trust", "policy", "certificate"):
            self.assertIn(f"CFRelease({resource})", chain)
        self.assertEqual(KEYCHAIN.count("KeychainAccessCertificateChainForIdentity:"), 2)

    def test_certificate_panel_no_longer_duplicates_the_leaf_or_appends_nil(self):
        panel = declaration(KEYCHAIN, "+ (void)KeychainAccessOpenCertificatePanelForIdentity:")
        self.assertIn("certificateChain.count ? certificateChain : @[(id)certificateRef]", panel)
        self.assertIn("runModalForCertificates:certificates showGroup:YES", panel)
        self.assertNotIn("addObjectsFromArray:", panel)

    def test_certificate_exports_keep_pem_format_and_release_owned_objects(self):
        for marker in ("+ (void)KeychainAccessExportCertificateForIdentity:",
                       "+ (void)KeychainAccessExportTrustedCertificatesToDirectory:"):
            export = declaration(KEYCHAIN, marker)
            self.assertIn("SecItemExport(certificate, kSecFormatX509Cert, kSecItemPemArmour, NULL, &pem)", export)
            self.assertIn("DDKeychainWritePrivateData((NSData *)pem,", export)
            self.assertIn("CFRelease(pem)", export)
        authorities = declaration(KEYCHAIN, "+ (void)KeychainAccessExportTrustedCertificatesToDirectory:")
        for domain in ("User", "Admin", "System"):
            self.assertIn("kSecTrustSettingsDomain" + domain, authorities)
        self.assertIn("NSFilePosixPermissions: @(0700)", authorities)
        self.assertIn("CFArrayRef certificates = NULL", authorities)
        self.assertIn("CFRelease(certificates)", authorities)

    def test_private_key_exports_are_encrypted_pem_without_a_subprocess(self):
        export = declaration(KEYCHAIN, "+ (void)KeychainAccessExportPrivateKeyForIdentity:")
        for statement in ("!password.length", "SecIdentityCopyPrivateKey(identity, &privateKey)",
                          "SecItemImportExportKeyParameters parameters", ".version = SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION",
                          ".passphrase = (CFStringRef)password",
                          "SecItemExport(privateKey, kSecFormatWrappedPKCS8, kSecItemPemArmour, &parameters, &pem)",
                          "DDKeychainWritePrivateData((NSData *)pem, path)", "CFRelease(pem)", "CFRelease(privateKey)"):
            self.assertIn(statement, export)
        self.assertNotRegex(KEYCHAIN, r"NSTask|/usr/bin/openssl|sleepForTimeInterval|@\"p12\"|pass:%@")
        self.assertNotIn("SecKeyCopyExternalRepresentation", export)

    def test_staging_is_owner_only_and_publication_waits_for_complete_write(self):
        writer = declaration(KEYCHAIN, "static BOOL DDKeychainWritePrivateData(")
        self.assertIn('stringByAppendingString:@".XXXXXX"', writer)
        order = [writer.index(item) for item in (
            "mkstemp(temporaryPath)", "FD_CLOEXEC", "fchmod(descriptor, S_IRUSR | S_IWUSR)",
            "write(descriptor, bytes + offset, data.length - offset)", "close(descriptor)",
            "rename(temporaryPath, [path fileSystemRepresentation])",
        )]
        self.assertEqual(order, sorted(order))
        self.assertIn("while (!failure && offset < data.length)", writer)
        self.assertIn("count < 0 && errno == EINTR", writer)
        self.assertIn("offset += (NSUInteger)count", writer)
        self.assertIn("if (!failure && rename(", writer)
        self.assertIn("if (failure)\n            unlink(temporaryPath)", writer)
        self.assertIn("free(temporaryPath)", writer)

    def test_seed_uses_system_randomness_and_fails_on_random_or_write_errors(self):
        seed = declaration(KEYCHAIN, "+ (void)generatePseudoRandomFileToPath:")
        self.assertIn("SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes)", seed)
        self.assertLess(seed.index("if (status != errSecSuccess)"), seed.index("DDKeychainWritePrivateData("))
        self.assertEqual(seed.count("[NSException raise:"), 2)
        self.assertNotRegex(seed, r"mouseLocation|NSDate|timeIntervalSince1970")

    def test_temporary_password_is_immutable_strong_random_and_initialized_once(self):
        password = declaration(TLS, "+ (NSString*) TLS_PRIVATE_KEY_PASSWORD")
        for statement in ("static dispatch_once_t onceToken", "dispatch_once(&onceToken", "uint8_t bytes[32]",
                          "arc4random_buf(bytes, sizeof(bytes))", "base64EncodedStringWithOptions:0] copy]"):
            self.assertIn(statement, password)
        self.assertNotRegex(password, r"arc4random\(\)|NSMutableString|appendFormat|letters")

    def test_dcmtk_keeps_existing_password_and_certificate_verification_modes(self):
        for name in ("DCMTKQueryRetrieveSCP.mm", "DCMTKQueryNode.mm", "DCMTKStoreSCU.mm"):
            source = (SOURCES / name).read_text()
            for statement in ("[DICOMTLS TLS_PRIVATE_KEY_PASSWORD]", "SSL_FILETYPE_PEM",
                              "DCV_requireCertificate", "DCV_checkCertificate", "DCV_ignoreCertificate",
                              "setCertificateVerification(_certVerification)"):
                self.assertIn(statement, source, name)
        layer = (ROOT / "DCMTK/dcmtls/libsrc/tlslayer.cc").read_text()
        self.assertIn("SSL_CTX_use_PrivateKey_file", layer)
        pem_reader = (ROOT / "OpenSSL/crypto/pem/pem_pkey.c").read_text()
        self.assertIn("PEM_STRING_PKCS8", pem_reader)
        self.assertIn("PKCS8_decrypt", pem_reader)


if __name__ == "__main__":
    unittest.main()
