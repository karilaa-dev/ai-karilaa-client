//go:build darwin && cgo

package main

/*
#cgo LDFLAGS: -framework CoreFoundation -framework Security
#include <CoreFoundation/CoreFoundation.h>
#include <Security/Security.h>
#include <string.h>

static CFMutableDictionaryRef account(void) {
    CFMutableDictionaryRef q=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
    CFDictionarySetValue(q,kSecClass,kSecClassGenericPassword);
    CFDictionarySetValue(q,kSecAttrService,CFSTR("app.karilaa.ai.chat"));
    CFDictionarySetValue(q,kSecAttrAccount,CFSTR("https://aitg.karilaa.dev"));
    return q;
}

static int read_session(char *buf, int size) {
    CFMutableDictionaryRef q=account();
    CFDictionarySetValue(q,kSecReturnData,kCFBooleanTrue);
    CFDictionarySetValue(q,kSecMatchLimit,kSecMatchLimitOne);
    CFTypeRef result=NULL;
    OSStatus status=SecItemCopyMatching(q,&result);
    CFRelease(q);
    if(status==errSecItemNotFound)return 0;
    if(status!=errSecSuccess || !result)return -1;
    CFIndex n=CFDataGetLength((CFDataRef)result);
    if(n>0 && n<=size)memcpy(buf,CFDataGetBytePtr((CFDataRef)result),n);
    CFRelease(result);
    return n>0 && n<=size ? (int)n : -1;
}
static int update_session(const char *buf,int len) {
    CFMutableDictionaryRef q=account();
    OSStatus rc;
    if(!len){
        rc=SecItemDelete(q);
        if(rc==errSecItemNotFound)rc=errSecSuccess;
    } else {
        CFDataRef data=CFDataCreate(NULL,(const UInt8 *)buf,len);
        CFMutableDictionaryRef changes=CFDictionaryCreateMutable(NULL,0,&kCFTypeDictionaryKeyCallBacks,&kCFTypeDictionaryValueCallBacks);
        CFDictionarySetValue(changes,kSecValueData,data);
        rc=SecItemUpdate(q,changes);
        if(rc==errSecItemNotFound) {
            CFDictionarySetValue(q,kSecValueData,data);
            CFDictionarySetValue(q,kSecAttrLabel,CFSTR("AI KaRiLaA Chat"));
            rc=SecItemAdd(q,NULL);
        }
        CFRelease(data);
        CFRelease(changes);
    }
    CFRelease(q);
    return rc;
}
*/
import "C"
import (
	"errors"
	"unsafe"
)

type keychain struct{}

var keychainError = errors.New("keychain unavailable")

func newVault() vault { return keychain{} }
func (keychain) load() (string, error) {
	var buf [128]byte
	n := C.read_session((*C.char)(unsafe.Pointer(&buf[0])), C.int(len(buf)))
	if n < 0 {
		return "", keychainError
	}
	return string(buf[:n]), nil
}
func (keychain) save(t string) error {
	if len(t) == 0 || C.update_session((*C.char)(unsafe.Pointer(unsafe.StringData(t))), C.int(len(t))) != 0 {
		return keychainError
	}
	return nil
}
func (keychain) clear() error {
	if C.update_session(nil, 0) != 0 {
		return keychainError
	}
	return nil
}
