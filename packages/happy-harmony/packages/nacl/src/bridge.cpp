// Minimal official N-API bridge over TweetNaCl 20140427, for OHOS and Node N-API.
// Byte inputs: Buffer or Uint8Array; byte outputs: Uint8Array. No hex parsing.
#include "napi/native_api.h"
#include <cstddef>
#include <cstring>
#include <cstdint>
#include <cstdlib>
extern "C" {
#include "../vendor/tweetnacl/tweetnacl.h"
}

static bool bytes(napi_env e,napi_value v,const unsigned char*& p,size_t& n) {
    // Uint8Array covers Node and ArkTS ArrayBuffer views without N-API Buffer extension.
    bool typed=false; napi_typedarray_type type=napi_uint8_array; size_t len=0,off=0;
    void *data=nullptr; napi_value array=nullptr;
    bool ok=napi_is_typedarray(e,v,&typed)==napi_ok&&typed&&
       napi_get_typedarray_info(e,v,&type,&len,&data,&array,&off)==napi_ok&&type==napi_uint8_array;
    if(!ok||(len&&!data)) {
        napi_throw_type_error(e,"ERR_INVALID_ARG_TYPE","expected Uint8Array");return false;
    }
    p=static_cast<unsigned char*>(data); n=len; return true;
}
static napi_value out(napi_env e,const unsigned char* p,size_t n) {
    void* data=nullptr; napi_value ab=nullptr;
    if(napi_create_arraybuffer(e,n,&data,&ab)!=napi_ok)return nullptr;
    auto* d=static_cast<unsigned char*>(data);
    for(size_t i=0;i<n;++i)d[i]=p?p[i]:0;
    return ab;
}
static napi_value fail(napi_env e,const char* message) {
    napi_throw_error(e,"ERR_CRYPTO_INVALID",message); return nullptr;
}
static napi_value success(napi_env e,bool ok,const unsigned char* p,size_t n) {
    if(!ok)return fail(e,"authentication or verification failed");
    napi_value r=out(e,p,n); napi_value b=nullptr;
    if(!r||napi_create_typedarray(e,napi_uint8_array,n,r,0,&b)!=napi_ok)return nullptr;
    return b;
}
static napi_value boxSeed(napi_env e,napi_callback_info info) {
    size_t argc=1; napi_value a[1]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char* seed;size_t len;
    if(argc!=1||!bytes(e,a[0],seed,len))return nullptr;
    if(len!=32)return fail(e,"box seed must be 32 bytes");
    unsigned char h[64],sk[32],pk[32];
    crypto_hash(h,seed,32);for(int i=0;i<32;i++)sk[i]=h[i];
    crypto_scalarmult_base(pk,sk);
    napi_value result=nullptr;
    if(napi_create_object(e,&result)!=napi_ok)return nullptr;
    napi_value skv=nullptr,pkv=nullptr;void *skb=nullptr,*pkb=nullptr;
    // Build native Uint8Array values directly, no ArrayBuffer bridge dependency.
    if(napi_create_typedarray(e,napi_uint8_array,32,out(e,sk,32),0,&skv)!=napi_ok||
       napi_create_typedarray(e,napi_uint8_array,32,out(e,pk,32),0,&pkv)!=napi_ok)return nullptr;
    napi_set_named_property(e,result,"secretKey",skv);
    napi_set_named_property(e,result,"publicKey",pkv);
    return result;
}
static napi_value secretboxEasy(napi_env e,napi_callback_info info) {
    size_t argc=3; napi_value a[3]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char *m,*nonce,*key;size_t ml,nl,kl;
    if(argc!=3||!bytes(e,a[0],m,ml)||!bytes(e,a[1],nonce,nl)||!bytes(e,a[2],key,kl))return nullptr;
    if(nl!=24||kl!=32)return fail(e,"nonce must be 24 bytes and key 32 bytes");
    unsigned char* padded=static_cast<unsigned char*>(calloc(ml+32,1));
    if(!padded)return fail(e,"allocation failed");
    crypto_secretbox(padded,m,ml,nonce,key);
    napi_value result=out(e,padded+16,ml+16);free(padded);return result;
}
static napi_value secretboxOpen(napi_env e,napi_callback_info info) {
    size_t argc=3; napi_value a[3]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char *c,*nonce,*key;size_t cl,nl,kl;
    if(argc!=3||!bytes(e,a[0],c,cl)||!bytes(e,a[1],nonce,nl)||!bytes(e,a[2],key,kl))return nullptr;
    if(nl!=24||kl!=32)return fail(e,"nonce must be 24 bytes and key 32 bytes");
    if(cl<16)return fail(e,"authentication failed");
    unsigned char* padded=static_cast<unsigned char*>(calloc(cl+16,1)); if(!padded)return fail(e,"allocation failed");
    memcpy(padded+16,c,cl);
    unsigned char* p=static_cast<unsigned char*>(malloc(cl-16));
    if(!p){free(padded);return fail(e,"allocation failed");}
    bool ok=padded&&crypto_secretbox_open(p,padded,cl,nonce,key)==0;
    napi_value r=success(e,ok,p,cl-16);free(p);free(padded);return r;
}
static napi_value boxEasy(napi_env e,napi_callback_info info) {
    size_t argc=4; napi_value a[4]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char *m,*nonce,*pk,*sk;size_t ml,nl,pkl,skl;
    if(argc!=4||!bytes(e,a[0],m,ml)||!bytes(e,a[1],nonce,nl)||!bytes(e,a[2],pk,pkl)||!bytes(e,a[3],sk,skl))return nullptr;
    if(nl!=24||pkl!=32||skl!=32)return fail(e,"nonce, public key and secret key sizes invalid");
    if(ml>SIZE_MAX-32)return fail(e,"message too large");
    unsigned char* padded=static_cast<unsigned char*>(calloc(ml+32,1));if(!padded)return fail(e,"allocation failed");
    int r=crypto_box(padded,m,ml,nonce,pk,sk);
    napi_value result=r==0?out(e,padded+16,ml+16):fail(e,"key agreement failed");free(padded);return result;
}
static napi_value boxOpen(napi_env e,napi_callback_info info) {
    size_t argc=4; napi_value a[4]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char *c,*nonce,*pk,*sk;size_t cl,nl,pkl,skl;
    if(argc!=4||!bytes(e,a[0],c,cl)||!bytes(e,a[1],nonce,nl)||!bytes(e,a[2],pk,pkl)||!bytes(e,a[3],sk,skl))return nullptr;
    if(nl!=24||pkl!=32||skl!=32)return fail(e,"nonce, public key and secret key sizes invalid");
    if(cl<16)return fail(e,"authentication failed");
    unsigned char* padded=static_cast<unsigned char*>(calloc(cl+16,1));if(!padded)return fail(e,"allocation failed");
    memcpy(padded+16,c,cl);
    unsigned char* p=static_cast<unsigned char*>(malloc(cl-16));if(!p){free(padded);return fail(e,"allocation failed");}
    bool ok=crypto_box_open(p,padded,cl,nonce,pk,sk)==0;
    napi_value r=success(e,ok,p,cl-16);free(p);free(padded);return r;
}
static napi_value signSeed(napi_env e,napi_callback_info info) {
    size_t argc=1; napi_value a[1]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char* seed;size_t len;
    if(argc!=1||!bytes(e,a[0],seed,len))return nullptr;
    if(len!=32)return fail(e,"sign seed must be 32 bytes");
    unsigned char sk[64],pk[64],h[64];
    crypto_hash(h,seed,32);
    for(int i=0;i<32;i++)sk[i]=h[i];
    for(int i=0;i<32;i++)sk[32+i]=seed[i];
    crypto_sign_keypair(pk,sk);
    napi_value result=nullptr;if(napi_create_object(e,&result)!=napi_ok)return nullptr;
    napi_value skv=nullptr,pkv=nullptr;
    if(napi_create_typedarray(e,napi_uint8_array,64,out(e,sk,64),0,&skv)!=napi_ok||
       napi_create_typedarray(e,napi_uint8_array,32,out(e,pk+32,32),0,&pkv)!=napi_ok)return nullptr;
    napi_set_named_property(e,result,"secretKey",skv);
    napi_set_named_property(e,result,"publicKey",pkv);
    return result;
}
static napi_value signDetached(napi_env e,napi_callback_info info) {
    size_t argc=2; napi_value a[2]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char *m,*sk;size_t ml,skl;
    if(argc!=2||!bytes(e,a[0],m,ml)||!bytes(e,a[1],sk,skl))return nullptr;
    if(skl!=64)return fail(e,"secret key must be 64 bytes seed || public key");
    if(ml>SIZE_MAX-64)return fail(e,"message too large");
    unsigned char* padded=static_cast<unsigned char*>(calloc(ml+64,1));if(!padded)return fail(e,"allocation failed");
    memcpy(padded+64,m,ml);unsigned long long len=0;
    int r=crypto_sign(padded,&len,padded+64,ml,sk);
    napi_value result=r==0?out(e,padded,ml+64):fail(e,"signing failed");free(padded);return result;
}
static napi_value signVerify(napi_env e,napi_callback_info info) {
    size_t argc=3; napi_value a[3]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char *m,*sig,*pk;size_t ml,sl,pkl;
    if(argc!=3||!bytes(e,a[0],m,ml)||!bytes(e,a[1],sig,sl)||!bytes(e,a[2],pk,pkl))return nullptr;
    if(sl!=64||pkl!=32)return fail(e,"signature and public key must be 64 and 32 bytes");
    napi_value result=nullptr;napi_get_boolean(e,false,&result);
    if(ml>SIZE_MAX-64)return fail(e,"message too large");
    unsigned char* padded=static_cast<unsigned char*>(calloc(ml+128,1));if(!padded)return fail(e,"allocation failed");
    memcpy(padded,sig,64);memcpy(padded+64,m,ml);unsigned long long len=0;
    if(crypto_sign_open(padded,&len,padded+64,ml,pk)==0&&len==ml)napi_get_boolean(e,true,&result);
    free(padded);return result;
}
static napi_value hashSha512(napi_env e,napi_callback_info info) {
    size_t argc=1; napi_value a[1]; napi_get_cb_info(e,info,&argc,a,nullptr,nullptr);
    const unsigned char* m;size_t ml;
    if(argc!=1||!bytes(e,a[0],m,ml))return nullptr;
    unsigned char h[64];crypto_hash(h,m,ml);return out(e,h,64);
}
extern "C" __attribute__((visibility("default"))) NAPI_MODULE_EXPORT napi_value init(napi_env e,napi_value exports) {
    const napi_property_descriptor entries[] = {
        {"boxSeedKeypair",nullptr,boxSeed,nullptr,nullptr,nullptr,napi_default},
        {"secretboxEasy",nullptr,secretboxEasy,nullptr,nullptr,nullptr,napi_default},
        {"secretboxOpen",nullptr,secretboxOpen,nullptr,nullptr,nullptr,napi_default},
        {"boxEasy",nullptr,boxEasy,nullptr,nullptr,nullptr,napi_default},
        {"boxOpen",nullptr,boxOpen,nullptr,nullptr,nullptr,napi_default},
        {"signSeedKeypair",nullptr,signSeed,nullptr,nullptr,nullptr,napi_default},
        {"signDetached",nullptr,signDetached,nullptr,nullptr,nullptr,napi_default},
        {"signVerify",nullptr,signVerify,nullptr,nullptr,nullptr,napi_default},
        {"sha512",nullptr,hashSha512,nullptr,nullptr,nullptr,napi_default}
    };
    napi_define_properties(e,exports,sizeof(entries)/sizeof(entries[0]),entries);return exports;
}
extern "C" __attribute__((visibility("default"))) void napi_module_register(napi_module* mod);
static void register_happy_nacl() {
    napi_module module={1,0,__FILE__,init,"happy_nacl",nullptr,{0,0,0,0}};
    napi_module_register(&module);
}
#if defined(__APPLE__)
__attribute__((constructor)) static void register_happy_nacl_ctor() { register_happy_nacl(); }
#else
typedef void (*happy_napi_register)(void); // ELF init array: register after libace_napi loads.
__attribute__((used,section(".init_array"))) static happy_napi_register register_happy_nacl_entry=register_happy_nacl;
#endif
