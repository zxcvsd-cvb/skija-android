// 补齐 skija 0.93.6 (JetBrains 发布版) 里有、但 0.93.0 源码里没有的 JNI 符号。
//
// 0.93.6 的 skija-shared 比 0.93.0 多出这几个 native 声明：
//   org.jetbrains.skija.resources.FileResourceProvider._nMake(String, boolean)
//   org.jetbrains.skija.resources.CachingResourceProvider._nMake(long)
//   org.jetbrains.skija.resources.DataURIResourceProviderProxy._nMake(long, boolean)
//   org.jetbrains.skija.skottie.AnimationBuilder._nSetResourceProvider(long, long)
//
// 不补的话，mod 只要碰到 skottie / 资源加载（比如播放 Lottie 动画）就会
// UnsatisfiedLinkError。补上后与官方 skija-windows-0.93.6 的符号表对齐。

#include <jni.h>
#include "SkResources.h"
#include "Skottie.h"
#include "interop.hh"

using namespace skresources;

// ---- org.jetbrains.skija.resources.FileResourceProvider ----

extern "C" JNIEXPORT jlong JNICALL Java_org_jetbrains_skija_resources_FileResourceProvider__1nMake
  (JNIEnv* env, jclass jclass, jstring baseDirStr, jboolean predecode) {
    SkString baseDir = skString(env, baseDirStr);
    FileResourceProvider* ptr = FileResourceProvider::Make(baseDir, predecode).release();
    return reinterpret_cast<jlong>(ptr);
}

// ---- org.jetbrains.skija.resources.CachingResourceProvider ----

extern "C" JNIEXPORT jlong JNICALL Java_org_jetbrains_skija_resources_CachingResourceProvider__1nMake
  (JNIEnv* env, jclass jclass, jlong rpPtr) {
    ResourceProvider* rp = reinterpret_cast<ResourceProvider*>(static_cast<uintptr_t>(rpPtr));
    CachingResourceProvider* ptr = CachingResourceProvider::Make(sk_ref_sp(rp)).release();
    return reinterpret_cast<jlong>(ptr);
}

// ---- org.jetbrains.skija.resources.DataURIResourceProviderProxy ----

extern "C" JNIEXPORT jlong JNICALL Java_org_jetbrains_skija_resources_DataURIResourceProviderProxy__1nMake
  (JNIEnv* env, jclass jclass, jlong rpPtr, jboolean predecode) {
    ResourceProvider* rp = reinterpret_cast<ResourceProvider*>(static_cast<uintptr_t>(rpPtr));
    DataURIResourceProviderProxy* ptr = DataURIResourceProviderProxy::Make(sk_ref_sp(rp), predecode).release();
    return reinterpret_cast<jlong>(ptr);
}

// ---- org.jetbrains.skija.skottie.AnimationBuilder ----

extern "C" JNIEXPORT void JNICALL Java_org_jetbrains_skija_skottie_AnimationBuilder__1nSetResourceProvider
  (JNIEnv* env, jclass jclass, jlong ptr, jlong resourceProviderPtr) {
    skottie::Animation::Builder* instance = reinterpret_cast<skottie::Animation::Builder*>(static_cast<uintptr_t>(ptr));
    ResourceProvider* rp = reinterpret_cast<ResourceProvider*>(static_cast<uintptr_t>(resourceProviderPtr));
    instance->setResourceProvider(sk_ref_sp(rp));
}
