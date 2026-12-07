// Android GL bridge for skija.
//
// The prebuilt libskia.a was configured with SK_GL + EGL, so
// GrGLMakeNativeInterface() resolves gl* through the *system* libEGL/libGLESv2
// that the shared object was linked against.  On Android launchers that is the
// wrong library: FCL / PojavUltimate load their own EGL (MobileGL) and GL entry
// points (SimpleFPEWrapper) at runtime, and the system EGL has no current
// context on the render thread.  eglGetCurrentDisplay() returns EGL_NO_DISPLAY,
// GrGLMakeAssembledInterface() bails out, GrDirectContext::MakeGL() returns
// nullptr and skija throws "Can't wrap nullptr".
//
// This file replaces Java_org_jetbrains_skija_DirectContext__1nMakeGL on Android
// with a version that resolves the GL entry points from the libraries that are
// actually backing the current context, discovered from the environment the
// launcher sets (SFPEW_EGL / SDL_EGL_LIBRARY / POJAVEXEC_EGL for EGL,
// SDL_OPENGL_LIBRARY for GL) and from the usual SONAMEs.

#if defined(SKIJA_ANDROID_GL_BRIDGE)

#include <jni.h>
#include <dlfcn.h>
#include <cstdlib>
#include <cstdio>
#include <android/log.h>

#include "GrDirectContext.h"
#include "include/gpu/gl/GrGLAssembleInterface.h"
#include "include/gpu/gl/GrGLInterface.h"

#define SKIJA_LOG_TAG "skija-gl"
// Launchers usually capture the game's stdout/stderr into their own log file,
// while logcat needs adb.  Emit to both so the same line is visible either way.
#define SKIJA_LOGI(...) do { __android_log_print(ANDROID_LOG_INFO, SKIJA_LOG_TAG, __VA_ARGS__); \
                             fprintf(stderr, "[skija-gl] " __VA_ARGS__); fputc('\n', stderr); fflush(stderr); } while (0)
#define SKIJA_LOGW(...) do { __android_log_print(ANDROID_LOG_WARN, SKIJA_LOG_TAG, __VA_ARGS__); \
                             fprintf(stderr, "[skija-gl][WARN] " __VA_ARGS__); fputc('\n', stderr); fflush(stderr); } while (0)

#ifndef GL_VERSION
#define GL_VERSION 0x1F02
#endif

namespace {

using EglGetProcAddressFn = void* (*)(const char*);
using GlGetStringFn = const unsigned char* (*)(unsigned int);

// Resolution order: eglGetProcAddress first (what Skia's own EGL path does), or
// dlsym on the GL library first (what LWJGL effectively does when it binds the
// game's GL).  We try both and keep whichever assembles a validating interface.
enum Mode {
    kEglFirst = 0,
    kGlFirst = 1,
};

struct GlHandles {
    void* egl = nullptr;
    void* gl = nullptr;
    EglGetProcAddressFn eglGetProc = nullptr;
    void* extra[6] = {nullptr, nullptr, nullptr, nullptr, nullptr, nullptr};
    int extraCount = 0;
};

// dlopen() a library the launcher has almost certainly loaded already.
// RTLD_NOLOAD first so we never disturb the launcher's own loader state; if it
// is not loaded yet fall back to a normal RTLD_NOW|RTLD_GLOBAL open.
void* openExisting(const char* path) {
    if (path == nullptr || path[0] == '\0')
        return nullptr;
    void* h = dlopen(path, RTLD_NOW | RTLD_NOLOAD);
    if (h != nullptr)
        return h;
    return dlopen(path, RTLD_NOW | RTLD_GLOBAL);
}

void addExtra(GlHandles& h, const char* path) {
    if (path == nullptr || path[0] == '\0')
        return;
    if (h.extraCount >= 6)
        return;
    void* lib = openExisting(path);
    if (lib == nullptr)
        return;
    for (int i = 0; i < h.extraCount; i++) {
        if (h.extra[i] == lib)
            return;
    }
    h.extra[h.extraCount++] = lib;
}

GlHandles buildHandles() {
    GlHandles h;

    const char* eglCandidates[] = {
        getenv("SFPEW_EGL"),
        getenv("SDL_EGL_LIBRARY"),
        getenv("POJAVEXEC_EGL"),
        getenv("LIBGL_EGL"),
        getenv("MANGOHUD_EGL"),
        "libMobileGL.so",
        "libEGL.so",
        nullptr
    };
    for (int i = 0; eglCandidates[i] != nullptr && h.egl == nullptr; i++)
        h.egl = openExisting(eglCandidates[i]);

    const char* glCandidates[] = {
        getenv("SDL_OPENGL_LIBRARY"),
        getenv("POJAVEXEC_GL"),
        getenv("LIBGL_NAME"),
        getenv("LIBGL_ES"),
        "libSimpleFPEWrapper.so",
        "libGLESv2.so",
        "libGL.so",
        nullptr
    };
    for (int i = 0; glCandidates[i] != nullptr && h.gl == nullptr; i++)
        h.gl = openExisting(glCandidates[i]);

    if (h.egl != nullptr)
        h.eglGetProc = reinterpret_cast<EglGetProcAddressFn>(dlsym(h.egl, "eglGetProcAddress"));
    if (h.eglGetProc == nullptr && h.gl != nullptr)
        h.eglGetProc = reinterpret_cast<EglGetProcAddressFn>(dlsym(h.gl, "eglGetProcAddress"));

    // Keep every candidate around: MobileGL exports gl* as well and the FPE
    // wrapper forwards some of them, so any handle may answer.
    addExtra(h, "libMobileGL.so");
    addExtra(h, "libSimpleFPEWrapper.so");
    addExtra(h, getenv("SFPEW_EGL"));
    addExtra(h, getenv("SDL_OPENGL_LIBRARY"));
    addExtra(h, getenv("POJAVEXEC_EGL"));

    SKIJA_LOGI("egl=%p gl=%p eglGetProcAddress=%p extras=%d",
               h.egl, h.gl, reinterpret_cast<void*>(h.eglGetProc), h.extraCount);
    return h;
}

GlHandles& handles() {
    static GlHandles h = buildHandles();
    return h;
}

GrGLFuncPtr resolve(GlHandles& h, int mode, const char* name) {
    if (mode == kGlFirst) {
        if (h.gl != nullptr) {
            void* p = dlsym(h.gl, name);
            if (p != nullptr)
                return reinterpret_cast<GrGLFuncPtr>(p);
        }
        if (h.eglGetProc != nullptr) {
            void* p = h.eglGetProc(name);
            if (p != nullptr)
                return reinterpret_cast<GrGLFuncPtr>(p);
        }
    } else {
        if (h.eglGetProc != nullptr) {
            void* p = h.eglGetProc(name);
            if (p != nullptr)
                return reinterpret_cast<GrGLFuncPtr>(p);
        }
        if (h.gl != nullptr) {
            void* p = dlsym(h.gl, name);
            if (p != nullptr)
                return reinterpret_cast<GrGLFuncPtr>(p);
        }
    }
    if (h.egl != nullptr) {
        void* p = dlsym(h.egl, name);
        if (p != nullptr)
            return reinterpret_cast<GrGLFuncPtr>(p);
    }
    for (int i = 0; i < h.extraCount; i++) {
        void* p = dlsym(h.extra[i], name);
        if (p != nullptr)
            return reinterpret_cast<GrGLFuncPtr>(p);
    }
    return reinterpret_cast<GrGLFuncPtr>(dlsym(RTLD_DEFAULT, name));
}

GrGLFuncPtr skijaGetGlProcEglFirst(void*, const char name[]) {
    return resolve(handles(), kEglFirst, name);
}

GrGLFuncPtr skijaGetGlProcGlFirst(void*, const char name[]) {
    return resolve(handles(), kGlFirst, name);
}

// Log the GL version we can actually see through a given resolver.  This is the
// single most useful line when the interface still does not validate.
void logVersion(const char* which, GrGLGetProc getProc) {
    auto getString = reinterpret_cast<GlGetStringFn>(getProc(nullptr, "glGetString"));
    if (getString == nullptr) {
        SKIJA_LOGW("[%s] glGetString not found", which);
        return;
    }
    const unsigned char* version = getString(GL_VERSION);
    if (version == nullptr) {
        SKIJA_LOGW("[%s] glGetString(GL_VERSION) returned null (no current context?)", which);
        return;
    }
    SKIJA_LOGI("[%s] GL_VERSION = %s", which, reinterpret_cast<const char*>(version));
}

sk_sp<const GrGLInterface> assemble(const char* which, GrGLGetProc getProc) {
    const char* label = which;

    sk_sp<const GrGLInterface> iface = GrGLMakeAssembledInterface(nullptr, getProc);
    if (iface != nullptr) {
        SKIJA_LOGI("[%s] assembled interface ok (auto)", label);
        return iface;
    }
    SKIJA_LOGW("[%s] auto assembly failed, retrying as GLES", label);
    iface = GrGLMakeAssembledGLESInterface(nullptr, getProc);
    if (iface != nullptr) {
        SKIJA_LOGI("[%s] assembled interface ok (GLES)", label);
        return iface;
    }
    SKIJA_LOGW("[%s] GLES assembly failed, retrying as desktop GL", label);
    iface = GrGLMakeAssembledGLInterface(nullptr, getProc);
    if (iface != nullptr)
        SKIJA_LOGI("[%s] assembled interface ok (GL)", label);
    return iface;
}

sk_sp<const GrGLInterface> makeGlInterface() {
    // The launcher binds the game's gl* entry points from its own GL library
    // (SDL_OPENGL_LIBRARY -> libSimpleFPEWrapper.so under FCL), so dlsym()ing
    // that library first gives us exactly the functions the game itself calls,
    // with whatever desktop-GL emulation it advertises.  Fall back to
    // eglGetProcAddress, then to the launcher-independent default.
    logVersion("gl-first", skijaGetGlProcGlFirst);
    logVersion("egl-first", skijaGetGlProcEglFirst);

    sk_sp<const GrGLInterface> iface = assemble("gl-first", skijaGetGlProcGlFirst);
    if (iface == nullptr)
        iface = assemble("egl-first", skijaGetGlProcEglFirst);
    if (iface == nullptr) {
        SKIJA_LOGW("both resolvers failed, falling back to GrGLMakeNativeInterface()");
        iface = GrGLMakeNativeInterface();
    }
    return iface;
}

}  // namespace

extern "C" JNIEXPORT jlong JNICALL Java_org_jetbrains_skija_DirectContext__1nMakeGL
  (JNIEnv* env, jclass jclass) {
    (void) env;
    (void) jclass;

    sk_sp<const GrGLInterface> iface = makeGlInterface();
    if (iface == nullptr) {
        SKIJA_LOGW("could not assemble a GrGLInterface; no usable GL library found");
        return 0;
    }

    sk_sp<GrDirectContext> context = GrDirectContext::MakeGL(iface);
    if (context == nullptr) {
        SKIJA_LOGW("GrGLInterface assembled but GrDirectContext::MakeGL() failed");
        return 0;
    }

    SKIJA_LOGI("GrDirectContext::MakeGL -> %p", context.get());
    return reinterpret_cast<jlong>(context.release());
}

#endif  // SKIJA_ANDROID_GL_BRIDGE
