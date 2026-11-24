/*=========================================================================
 This file is part of the Horos Project (www.horosproject.org)
 
 Horos is free software: you can redistribute it and/or modify
 it under the terms of the GNU Lesser General Public License as published by
 the Free Software Foundation,  version 3 of the License.
 
 The Horos Project was based originally upon the OsiriX Project which at the time of
 the code fork was licensed as a LGPL project.  However, not all of the the source-code
 was properly documented and file headers were not all updated with the appropriate
 license terms. The Horos Project, originally was licensed under the  GNU GPL license.
 However, contributors to the software since that time have agreed to modify the license
 to the GNU LGPL in order to be conform to the changes previously made to the
 OsiriX Project.
 
 Horos is distributed in the hope that it will be useful, but
 WITHOUT ANY WARRANTY EXPRESS OR IMPLIED, INCLUDING ANY WARRANTY OF
 MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE OR USE.  See the
 GNU Lesser General Public License for more details.
 
 You should have received a copy of the GNU Lesser General Public License
 along with Horos.  If not, see http://www.gnu.org/licenses/lgpl.html
 
 Prior versions of this file were published by the OsiriX team pursuant to
 the below notice and licensing protocol.
 ============================================================================
 Program:   OsiriX
  Copyright (c) OsiriX Team
  All rights reserved.
  Distributed under GNU - LGPL
  
  See http://www.osirix-viewer.com/copyright.html for details.
     This software is distributed WITHOUT ANY WARRANTY; without even
     the implied warranty of MERCHANTABILITY or FITNESS FOR A PARTICULAR
     PURPOSE.
 ============================================================================*/

#import "DDKeychain.h"
#include <errno.h>
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

static NSMutableDictionary *lockedFiles = nil;
static NSRecursiveLock *lockFile = nil;

// Stage exports in an owner-only file, then publish the complete file without
// following an existing destination symlink or exposing partial key material.
static BOOL DDKeychainWritePrivateData(NSData *data, NSString *path)
{
    if (!data || !path.length)
        return NO;

    char *temporaryPath = strdup([[path stringByAppendingString:@".XXXXXX"] fileSystemRepresentation]);
    if (!temporaryPath)
        return NO;

    int descriptor = mkstemp(temporaryPath);
    int failure = descriptor < 0 ? errno : 0;
    if (descriptor >= 0)
    {
        if (fcntl(descriptor, F_SETFD, FD_CLOEXEC) < 0 || fchmod(descriptor, S_IRUSR | S_IWUSR) < 0)
            failure = errno;

        const uint8_t *bytes = data.bytes;
        NSUInteger offset = 0;
        while (!failure && offset < data.length)
        {
            ssize_t count = write(descriptor, bytes + offset, data.length - offset);
            if (count < 0 && errno == EINTR)
                continue;
            if (count <= 0)
                failure = count < 0 ? errno : EIO;
            else
                offset += (NSUInteger)count;
        }
        if (close(descriptor) < 0 && !failure)
            failure = errno;
        if (!failure && rename(temporaryPath, [path fileSystemRepresentation]) < 0)
            failure = errno;
        if (failure)
            unlink(temporaryPath);
    }
    free(temporaryPath);

    if (failure)
        NSLog(@"Keychain export could not write %@: %s", path, strerror(failure));
    return failure == 0;
}


@implementation DDKeychain

////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////
#pragma mark Utilities:
////////////////////////////////////////////////////////////////////////////////////////////////////////////////////////

/**
 * Creates (if necessary) and returns a temporary directory for the application.
 *
 * A general temporary directory is provided for each user by the OS.
 * This prevents conflicts between the same application running on multiple user accounts.
 * We take this a step further by putting everything inside another subfolder, identified by our application name.
**/
+ (NSString *)applicationTemporaryDirectory
{
	NSString *userTempDir = NSTemporaryDirectory();
	NSString *appTempDir = [userTempDir stringByAppendingPathComponent:@"Horos Keychain"];
	
	NSFileManager *fileManager = [NSFileManager defaultManager];
	if([fileManager fileExistsAtPath:appTempDir] == NO)
	{
		[fileManager createDirectoryAtPath:appTempDir withIntermediateDirectories:YES attributes:nil error:NULL];
	}
	
	return appTempDir;
}

/**
 * Simple utility class to convert a SecExternalFormat into a string suitable for printing/logging.
**/
+ (NSString *)stringForSecExternalFormat:(SecExternalFormat)extFormat
{
	switch(extFormat)
	{
		case kSecFormatUnknown              : return @"kSecFormatUnknown";
			
		/* Asymmetric Key Formats */
		case kSecFormatOpenSSL              : return @"kSecFormatOpenSSL";
		case kSecFormatSSH                  : return @"kSecFormatSSH - Not Supported";
		case kSecFormatBSAFE                : return @"kSecFormatBSAFE";
			
		/* Symmetric Key Formats */
		case kSecFormatRawKey               : return @"kSecFormatRawKey";
			
		/* Formats for wrapped symmetric and private keys */
		case kSecFormatWrappedPKCS8         : return @"kSecFormatWrappedPKCS8";
		case kSecFormatWrappedOpenSSL       : return @"kSecFormatWrappedOpenSSL";
		case kSecFormatWrappedSSH           : return @"kSecFormatWrappedSSH - Not Supported";
		case kSecFormatWrappedLSH           : return @"kSecFormatWrappedLSH - Not Supported";
			
		/* Formats for certificates */
		case kSecFormatX509Cert             : return @"kSecFormatX509Cert";
			
		/* Aggregate Types */
		case kSecFormatPEMSequence          : return @"kSecFormatPEMSequence";
		case kSecFormatPKCS7                : return @"kSecFormatPKCS7";
		case kSecFormatPKCS12               : return @"kSecFormatPKCS12";
		case kSecFormatNetscapeCertSequence : return @"kSecFormatNetscapeCertSequence";
			
		default                             : return @"Unknown";
	}
}

/**
 * Simple utility class to convert a SecExternalItemType into a string suitable for printing/logging.
**/
+ (NSString *)stringForSecExternalItemType:(SecExternalItemType)itemType
{
	switch(itemType)
	{
		case kSecItemTypeUnknown     : return @"kSecItemTypeUnknown";
			
		case kSecItemTypePrivateKey  : return @"kSecItemTypePrivateKey";
		case kSecItemTypePublicKey   : return @"kSecItemTypePublicKey";
		case kSecItemTypeSessionKey  : return @"kSecItemTypeSessionKey";
		case kSecItemTypeCertificate : return @"kSecItemTypeCertificate";
		case kSecItemTypeAggregate   : return @"kSecItemTypeAggregate";
		
		default                      : return @"Unknown";
	}
}

+ (NSString *)stringForError:(OSStatus)status;
{
	CFStringRef msg = SecCopyErrorMessageString(status, NULL);
	if (!msg)
		return [NSString stringWithFormat:@"Security error %ld", (long)status];
	NSString *errorMsg = [NSString stringWithString:(NSString*)msg];
	CFRelease(msg);
	
	return errorMsg;
}

# pragma mark Keychain Access


+ (NSArray *)KeychainAccessCertificatesList {
    NSDictionary *query = @{
        (id)kSecClass: (id)kSecClassIdentity,
        (id)kSecMatchLimit: (id)kSecMatchLimitAll,
        (id)kSecReturnAttributes: @YES,
        (id)kSecReturnRef: @YES
    };
    CFTypeRef matches = NULL;
    OSStatus status = SecItemCopyMatching((CFDictionaryRef)query, &matches);
    if (status != errSecSuccess)
    {
        if (matches)
            CFRelease(matches);
        if (status == errSecItemNotFound)
            return @[];
        NSLog(@"SecItemCopyMatching identities: %@", [self stringForError:status]);
        return nil;
    }

    NSMutableArray *found = [NSMutableArray array];
    if (!matches || CFGetTypeID(matches) != CFArrayGetTypeID())
    {
        if (matches)
            CFRelease(matches);
        return found;
    }

    for (NSDictionary *attributes in (NSArray *)matches)
    {
        if ([[attributes objectForKey:(id)kSecAttrIsInvisible] boolValue])
            continue;
        SecIdentityRef identity = (SecIdentityRef)[attributes objectForKey:(id)kSecValueRef];
        if (!identity || CFGetTypeID(identity) != SecIdentityGetTypeID())
            continue;

        SecCertificateRef certificate = NULL;
        status = SecIdentityCopyCertificate(identity, &certificate);
        if (status != errSecSuccess || !certificate)
        {
            if (certificate)
                CFRelease(certificate);
            NSLog(@"SecIdentityCopyCertificate: %@", [self stringForError:status]);
            continue;
        }

        CFErrorRef error = NULL;
        CFDictionaryRef values = SecCertificateCopyValues(certificate, (CFArrayRef)@[(id)kSecOIDKeyUsage], &error);
        CFRelease(certificate);
        if (!values)
        {
            NSLog(@"Could not read certificate key usage: %@", (NSError *)error);
            if (error)
                CFRelease(error);
            continue;
        }
        NSDictionary *usage = [(NSDictionary *)values objectForKey:(id)kSecOIDKeyUsage];
        id usageValue = [usage objectForKey:(id)kSecPropertyKeyValue];
        NSUInteger flags = [usageValue respondsToSelector:@selector(unsignedIntegerValue)]
            ? [usageValue unsignedIntegerValue] : 0;
        // A missing/zero KeyUsage permits any use; otherwise require digitalSignature.
        if (!flags || (flags & 1))
            [found addObject:(id)identity];
        CFRelease(values);
        if (error)
            CFRelease(error);
    }
    CFRelease(matches);
    return found;
}

+ (void)KeychainAccessExportTrustedCertificatesToDirectory:(NSString*)directory;
{
    NSFileManager *fileManager = [NSFileManager defaultManager];
    if ([fileManager fileExistsAtPath:directory])
        return;
    NSError *error = nil;
    if (![fileManager createDirectoryAtPath:directory withIntermediateDirectories:NO
                               attributes:@{NSFilePosixPermissions: @(0700)} error:&error])
    {
        NSLog(@"Could not create TLS certificate directory: %@", error);
        return;
    }

    const SecTrustSettingsDomain domains[] = {
        kSecTrustSettingsDomainUser, kSecTrustSettingsDomainAdmin, kSecTrustSettingsDomainSystem
    };
    for (NSUInteger domainIndex = 0; domainIndex < sizeof(domains) / sizeof(domains[0]); domainIndex++)
    {
        CFArrayRef certificates = NULL;
        OSStatus status = SecTrustSettingsCopyCertificates(domains[domainIndex], &certificates);
        if (status != errSecSuccess)
        {
            if (certificates)
                CFRelease(certificates);
            if (status != errSecNoTrustSettings)
                NSLog(@"SecTrustSettingsCopyCertificates: %@", [self stringForError:status]);
            continue;
        }
        if (!certificates)
            continue;

        for (CFIndex index = 0; index < CFArrayGetCount(certificates); index++)
        {
            SecCertificateRef certificate = (SecCertificateRef)CFArrayGetValueAtIndex(certificates, index);
            CFDataRef pem = NULL;
            status = SecItemExport(certificate, kSecFormatX509Cert, kSecItemPemArmour, NULL, &pem);
            if (status == errSecSuccess && pem)
            {
                NSString *name = [NSString stringWithFormat:@"%lu_%ld.pem", (unsigned long)domainIndex, (long)index];
                DDKeychainWritePrivateData((NSData *)pem, [directory stringByAppendingPathComponent:name]);
            }
            else
                NSLog(@"SecItemExport certificate: %@", [self stringForError:status]);
            if (pem)
                CFRelease(pem);
        }
        CFRelease(certificates);
    }
}

// Returns a reference to the preferred identity, or NULL if none was found.
// Call the CFRelease function to release this object when you are finished with it.
+ (SecIdentityRef)KeychainAccessPreferredIdentityForName:(NSString*)name;
{
    if (!name.length)
        return NULL;
    // The modern API also finds preferences saved with the legacy ANY key usage.
    return SecIdentityCopyPreferred((CFStringRef)name, NULL, NULL);
}

+ (void)KeychainAccessSetPreferredIdentity:(SecIdentityRef)identity forName:(NSString*)name;
{
	if(identity && name.length)
	{
		OSStatus status = SecIdentitySetPreferred(identity, (CFStringRef)name, NULL);
		if(status!=errSecSuccess) NSLog(@"KeychainAccessSetPreferredIdentity:forName: error: %@", [DDKeychain stringForError:status]);
	}
}	

+ (NSString*)KeychainAccessCertificateCommonNameForIdentity:(SecIdentityRef)identity;
{
    if (!identity)
        return nil;
    SecCertificateRef certificate = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificate);
    if (status != errSecSuccess || !certificate)
    {
        if (certificate)
            CFRelease(certificate);
        return nil;
    }
    CFStringRef commonName = NULL;
    status = SecCertificateCopyCommonName(certificate, &commonName);
    if (status != errSecSuccess || !commonName)
    {
        if (commonName)
            CFRelease(commonName);
        commonName = SecCertificateCopySubjectSummary(certificate);
    }
    NSString *name = commonName ? [[(NSString *)commonName copy] autorelease] : nil;
    if (commonName)
        CFRelease(commonName);
    CFRelease(certificate);
    return name;
}

+ (NSImage*)KeychainAccessCertificateIconForIdentity:(SecIdentityRef)identity;
{
    if (!identity)
        return nil;
    SecCertificateRef certificate = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificate);
    if (status != errSecSuccess || !certificate)
    {
        if (certificate)
            CFRelease(certificate);
        return nil;
    }

    CFDataRef subject = SecCertificateCopyNormalizedSubjectSequence(certificate);
    CFDataRef issuer = SecCertificateCopyNormalizedIssuerSequence(certificate);
    // Preserve the self-issued badge heuristic for display only, never for trust.
    BOOL selfIssued = subject && issuer && CFEqual(subject, issuer);
    if (subject)
        CFRelease(subject);
    if (issuer)
        CFRelease(issuer);
    CFRelease(certificate);
    return [NSImage imageNamed:selfIssued ? @"CertSmallRoot.tif" : @"CertSmallStd.tif"];
}

+ (NSArray*)KeychainAccessCertificateChainForIdentity:(SecIdentityRef)identity;
{
    if (!identity)
        return nil;
    SecCertificateRef certificate = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificate);
    if (status != errSecSuccess || !certificate)
    {
        if (certificate)
            CFRelease(certificate);
        return nil;
    }

    NSArray *result = @[(id)certificate];
    SecPolicyRef policy = SecPolicyCreateSSL(YES, NULL);
    SecTrustRef trust = NULL;
    if (policy)
    {
        status = SecTrustCreateWithCertificates(certificate, policy, &trust);
        if (status == errSecSuccess && trust)
        {
            // Build a chain for the certificate inspector, including untrusted
            // identities. This result is not a TLS peer-acceptance decision.
            CFErrorRef error = NULL;
            (void)SecTrustEvaluateWithError(trust, &error);
            CFArrayRef chain = SecTrustCopyCertificateChain(trust);
            if (chain && CFArrayGetCount(chain) > 0)
                result = [NSArray arrayWithArray:(NSArray *)chain];
            if (chain)
                CFRelease(chain);
            if (error)
                CFRelease(error);
        }
        else
            NSLog(@"SecTrustCreateWithCertificates: %@", [self stringForError:status]);
        if (trust)
            CFRelease(trust);
        CFRelease(policy);
    }
    CFRelease(certificate);
    return result;
}

+ (void)KeychainAccessExportCertificateForIdentity:(SecIdentityRef)identity toPath:(NSString*)path;
{
    if (!identity || !path.length || [[NSFileManager defaultManager] fileExistsAtPath:path])
        return;

    SecCertificateRef certificate = NULL;
    OSStatus status = SecIdentityCopyCertificate(identity, &certificate);
    if (status != errSecSuccess || !certificate)
    {
        if (certificate)
            CFRelease(certificate);
        NSLog(@"SecIdentityCopyCertificate: %@", [self stringForError:status]);
        return;
    }

    CFDataRef pem = NULL;
    status = SecItemExport(certificate, kSecFormatX509Cert, kSecItemPemArmour, NULL, &pem);
    if (status == errSecSuccess && pem)
        DDKeychainWritePrivateData((NSData *)pem, path);
    else
        NSLog(@"SecItemExport certificate: %@", [self stringForError:status]);
    if (pem)
        CFRelease(pem);
    CFRelease(certificate);
}

+ (void)KeychainAccessExportPrivateKeyForIdentity:(SecIdentityRef)identity toPath:(NSString*)path cryptWithPassword:(NSString*)password;
{
    if (!identity || !path.length || !password.length || [[NSFileManager defaultManager] fileExistsAtPath:path])
        return;

    SecKeyRef privateKey = NULL;
    OSStatus status = SecIdentityCopyPrivateKey(identity, &privateKey);
    if (status != errSecSuccess || !privateKey)
    {
        if (privateKey)
            CFRelease(privateKey);
        NSLog(@"SecIdentityCopyPrivateKey: %@", [self stringForError:status]);
        return;
    }

    CFDataRef pem = NULL;
    SecItemImportExportKeyParameters parameters = {
        .version = SEC_KEY_IMPORT_EXPORT_PARAMS_VERSION,
        .passphrase = (CFStringRef)password
    };
    status = SecItemExport(privateKey, kSecFormatWrappedPKCS8, kSecItemPemArmour, &parameters, &pem);
    if (status == errSecSuccess && pem)
        DDKeychainWritePrivateData((NSData *)pem, path);
    else
        NSLog(@"SecItemExport private key: %@", [self stringForError:status]);
    if (pem)
        CFRelease(pem);
    CFRelease(privateKey);
}

+ (void)KeychainAccessOpenCertificatePanelForIdentity:(SecIdentityRef)identity;
{
	if(identity)
	{		
		SecCertificateRef certificateRef = NULL;
		SecIdentityCopyCertificate(identity, &certificateRef);
		if(certificateRef)
		{
			NSArray *certificateChain = [self KeychainAccessCertificateChainForIdentity:identity];
			NSArray *certificates = certificateChain.count ? certificateChain : @[(id)certificateRef];
			
			[[SFCertificatePanel sharedCertificatePanel] runModalForCertificates:certificates showGroup:YES];		
			CFRelease(certificateRef);
		}
	}
}

#pragma mark-

// Returns a reference to the preferred identity for DICOM TLS, or NULL if none was found.
// Call the CFRelease function to release this object when you are finished with it.
+ (SecIdentityRef)identityForLabel:(NSString*)label;
{
	return [self KeychainAccessPreferredIdentityForName:label];
}

+ (NSString*)certificateNameForLabel:(NSString*)label;
{
	SecIdentityRef identity = [DDKeychain identityForLabel:label];
	
	NSString *name = nil;
	if(identity)
	{
		name = [self KeychainAccessCertificateCommonNameForIdentity:identity];
		CFRelease(identity);
	}
	
	return name;
}

+ (NSImage*)certificateIconForLabel:(NSString*)label;
{
	SecIdentityRef identity = [DDKeychain identityForLabel:label];
	
	NSImage *icon = nil;
	if(identity)
	{
		icon = [DDKeychain KeychainAccessCertificateIconForIdentity:identity];
		CFRelease(identity);
	}
	
	return icon;
}

+ (void)openCertificatePanelForLabel:(NSString*)label;
{
	SecIdentityRef identity = [DDKeychain identityForLabel:label];
	if(identity)
	{
		[DDKeychain KeychainAccessOpenCertificatePanelForIdentity:identity];
		CFRelease(identity);
	}
}

#pragma mark Other Utilities

+ (void)generatePseudoRandomFileToPath:(NSString*)path;
{
    uint8_t bytes[64];
    int status = SecRandomCopyBytes(kSecRandomDefault, sizeof(bytes), bytes);
    if (status != errSecSuccess)
    {
        [NSException raise:NSInternalInconsistencyException
                    format:@"Could not generate TLS seed: %@", [self stringForError:status]];
        return;
    }
    if (!DDKeychainWritePrivateData([NSData dataWithBytes:bytes length:sizeof(bytes)], path))
        [NSException raise:NSInternalInconsistencyException format:@"Could not write TLS seed file %@", path];
}

+ (void)lockFile:(NSString*)path;
{
	if(!lockedFiles) lockedFiles = [[NSMutableDictionary dictionary] retain];
	
	@synchronized( lockedFiles)
	{
		int n=0;
		
		if([[lockedFiles allKeys] containsObject:path])
		{
			n = [(NSNumber*)[lockedFiles objectForKey:path] intValue];
		}
		
		[lockedFiles setObject:[NSNumber numberWithInt:n+1] forKey:path];
		NSLog(@"lockFile: %d %@", n+1, path);
	}
}

+ (void)unlockFile:(NSString*)path;
{	
	@synchronized( lockedFiles)
	{
		int n=0;
		
		if(lockedFiles)
		{
			if([[lockedFiles allKeys] containsObject:path])
			{
				n = [(NSNumber*)[lockedFiles objectForKey:path] intValue];
				n--;
				[lockedFiles setObject:[NSNumber numberWithInt:n] forKey:path];
				NSLog(@"unlockFile: %d %@", n, path);
			}
		}
		
		if(n==0)
		{
			[lockedFiles removeObjectForKey:path];
		}
	}
}

+ (void)lockTmpFiles;
{
	if(!lockFile) lockFile = [[NSRecursiveLock alloc] init];
	
	[lockFile lock];
}

+ (void)unlockTmpFiles;
{
	[lockFile unlock];
}

@end
