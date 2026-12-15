//
//  software.c
//  CWLRoots
//
//  Whether OpenGL ES is drawn by the processor. Blurring the desktop there
//  would take most of it, and SceneFX, unlike wlroots, doesn't look.
//

#include "CWLRoots.h"

#if defined(__linux__) && defined(CACAO_SCENEFX)

#include <EGL/egl.h>
#include <EGL/eglext.h>
#include <gbm.h>
#include <stdlib.h>
#include <string.h>
#include "server.h"

bool cwl_backend_draws_in_software(struct wlr_backend *backend) {
    // wlroots' own way to ask for it all the same.
    const char *allowed = getenv("WLR_RENDERER_ALLOW_SOFTWARE");
    if (allowed && strcmp(allowed, "1") == 0) {
        return false;
    }
    int fd = wlr_backend_get_drm_fd(backend);
    struct gbm_device *device = fd >= 0 ? gbm_create_device(fd) : NULL;
    if (!device) {
        return false;
    }

    bool software = false;
    PFNEGLGETPLATFORMDISPLAYEXTPROC get_platform_display =
        (PFNEGLGETPLATFORMDISPLAYEXTPROC)eglGetProcAddress("eglGetPlatformDisplayEXT");
    EGLDisplay display = get_platform_display
        ? get_platform_display(EGL_PLATFORM_GBM_KHR, device, NULL) : EGL_NO_DISPLAY;
    if (display != EGL_NO_DISPLAY && eglInitialize(display, NULL, NULL)) {
        // Mesa names its driver: swrast, or kms_swrast on a device with no
        // driver of its own. Others' drivers are for a GPU.
        const char *extensions = eglQueryString(display, EGL_EXTENSIONS);
        PFNEGLGETDISPLAYDRIVERNAMEPROC get_driver_name = NULL;
        if (extensions && strstr(extensions, "EGL_MESA_query_driver")) {
            get_driver_name = (PFNEGLGETDISPLAYDRIVERNAMEPROC)eglGetProcAddress("eglGetDisplayDriverName");
        }
        const char *name = get_driver_name ? get_driver_name(display) : NULL;
        software = name && strstr(name, "swrast") != NULL;
        wlr_log(WLR_INFO, "OpenGL ES is drawn by %s", name ? name : "an unnamed driver");
        eglTerminate(display);
    }
    gbm_device_destroy(device);
    return software;
}

#endif
