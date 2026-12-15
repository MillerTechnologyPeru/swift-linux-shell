//
//  fade.c
//  CWLRoots
//
//  Windows, and some of the shell's surfaces, come and go in a moment
//  instead of at once: one of the desktop's effects. They fade in as
//  they're mapped, and as they go a copy of them fades away, a window's
//  getting a little smaller.
//
//  What fades in is drawn where it is at its own size, so nothing that asks
//  where a window is has to know. Its nodes are found anew for each frame,
//  since they come and go as its client draws. What goes is a copy, because
//  the surface has nothing to show by then; its buffers are held until it's
//  gone.
//

#include "CWLRoots.h"

#if defined(__linux__)

#include <math.h>
#include <stdlib.h>
#include <string.h>
#include "server.h"

/// How long each takes, in milliseconds.
static const int fade_in_duration = 150;
static const int fade_out_duration = 130;

static const int fade_interval = 16;

/// How small a window that goes gets.
static const double end_scale = 0.95;

struct cwl_fade {
    struct wl_list link;
    struct wlr_scene_tree *tree;
    int64_t start;
    struct wl_event_source *timer;
    struct wl_listener tree_destroy;
    /// Whether it's a copy on its way out, which goes with the fade.
    bool is_copy;
    /// The copy as it was, and where, if it gets smaller.
    bool shrinks;
    struct cwl_snapshot snapshot;
};

// MARK: Opacity

/// Sets how opaque everything in a tree is.
static void set_opacity(struct wlr_scene_tree *tree, float opacity) {
    struct wlr_scene_node *node;
    wl_list_for_each(node, &tree->children, link) {
        if (node->type == WLR_SCENE_NODE_TREE) {
            set_opacity(wlr_scene_tree_from_node(node), opacity);
        } else if (node->type == WLR_SCENE_NODE_BUFFER) {
            wlr_scene_buffer_set_opacity(wlr_scene_buffer_from_node(node), opacity);
        }
#ifdef CACAO_SCENEFX
        else if (node->type == WLR_SCENE_NODE_BLUR) {
            wlr_scene_blur_set_alpha(wlr_scene_blur_from_node(node), opacity);
        }
#endif
    }
}

static double fade_progress(struct cwl_fade *fade) {
    int duration = fade->is_copy ? fade_out_duration : fade_in_duration;
    return fmin((double)(cwl_now_ms() - fade->start) / duration, 1);
}

static void fade_draw(struct cwl_fade *fade) {
    double e = cwl_ease(fade_progress(fade));
    float opacity = (float)(fade->is_copy ? 1 - e : e);
    if (fade->shrinks) {
        struct wlr_box box = cwl_snapshot_frame_box(&fade->snapshot);
        double scale = 1 + (end_scale - 1) * e;
        struct wlr_box smaller = { 0, 0, (int)lround(box.width * scale), (int)lround(box.height * scale) };
        smaller.x = box.x + (box.width - smaller.width) / 2;
        smaller.y = box.y + (box.height - smaller.height) / 2;
        cwl_snapshot_draw(&fade->snapshot, smaller, 1);
    }
    set_opacity(fade->tree, opacity);
}

// MARK: Running

static void fade_free(struct cwl_fade *fade) {
    wl_event_source_remove(fade->timer);
    wl_list_remove(&fade->tree_destroy.link);
    wl_list_remove(&fade->link);
    cwl_snapshot_finish(&fade->snapshot);
    free(fade);
}

static void fade_end(struct cwl_fade *fade) {
    struct wlr_scene_tree *tree = fade->tree;
    bool is_copy = fade->is_copy;
    fade_free(fade);
    if (is_copy) {
        wlr_scene_node_destroy(&tree->node);
    } else {
        set_opacity(tree, 1);
    }
}

static void fade_tree_destroy(struct wl_listener *listener, void *data) {
    struct cwl_fade *fade = wl_container_of(listener, fade, tree_destroy);
    fade_free(fade);
}

static int fade_tick(void *data) {
    struct cwl_fade *fade = data;
    if (fade_progress(fade) >= 1) {
        fade_end(fade);
        return 0;
    }
    fade_draw(fade);
    wl_event_source_timer_update(fade->timer, fade_interval);
    return 0;
}

static struct cwl_fade *fade_create(CWLServer *server, struct wlr_scene_tree *tree) {
    struct cwl_fade *fade = calloc(1, sizeof(*fade));
    if (!fade) {
        return NULL;
    }
    fade->tree = tree;
    fade->start = cwl_now_ms();
    fade->timer = wl_event_loop_add_timer(wl_display_get_event_loop(server->display), fade_tick, fade);
    if (!fade->timer) {
        free(fade);
        return NULL;
    }
    fade->tree_destroy.notify = fade_tree_destroy;
    wl_signal_add(&tree->node.events.destroy, &fade->tree_destroy);
    wl_list_insert(&server->fades, &fade->link);
    wl_event_source_timer_update(fade->timer, fade_interval);
    return fade;
}

static struct cwl_fade *fade_of(CWLServer *server, struct wlr_scene_tree *tree) {
    struct cwl_fade *fade;
    wl_list_for_each(fade, &server->fades, link) {
        if (fade->tree == tree) {
            return fade;
        }
    }
    return NULL;
}

void cwl_fade_in(CWLServer *server, struct wlr_scene_tree *tree) {
    cwl_fade_finish(server, tree);
    if (!server->effects) {
        return;
    }
    struct cwl_fade *fade = fade_create(server, tree);
    if (fade) {
        fade_draw(fade);
    }
}

void cwl_fade_committed(CWLServer *server, struct wlr_scene_tree *tree) {
    struct cwl_fade *fade = fade_of(server, tree);
    if (fade) {
        fade_draw(fade);
    }
}

void cwl_fade_finish(CWLServer *server, struct wlr_scene_tree *tree) {
    struct cwl_fade *fade = fade_of(server, tree);
    if (fade) {
        fade_end(fade);
    }
}

// MARK: Copies

static bool reject_input(struct wlr_scene_buffer *buffer, double *sx, double *sy) {
    return false;
}

/// Copies a buffer node with what it shows.
static struct wlr_scene_buffer *copy_buffer(struct wlr_scene_buffer *from, struct wlr_scene_tree *parent) {
    if (!from->buffer) {
        return NULL;
    }
    struct wlr_scene_buffer *copy = wlr_scene_buffer_create(parent, NULL);
    if (!copy) {
        return NULL;
    }
    copy->point_accepts_input = reject_input;
    wlr_scene_node_set_position(&copy->node, from->node.x, from->node.y);
    wlr_scene_buffer_set_dest_size(copy, from->dst_width, from->dst_height);
    wlr_scene_buffer_set_source_box(copy, &from->src_box);
    wlr_scene_buffer_set_transform(copy, from->transform);
    wlr_scene_buffer_set_filter_mode(copy, from->filter_mode);
#ifdef CACAO_SCENEFX
    wlr_scene_buffer_set_corner_radii(copy, from->corners);
#endif
    wlr_scene_buffer_set_buffer(copy, from->buffer);
    return copy;
}

/// Copies what a tree shows. The trees in `content`, which may be the tree
/// itself, are hidden already, as their surfaces are unmapped, and copied
/// all the same.
static void copy_tree(struct wlr_scene_tree *from, struct wlr_scene_tree *to, struct wlr_scene_node *content) {
    bool is_content = content == &from->node;
    struct wlr_scene_node *node;
    wl_list_for_each(node, &from->children, link) {
        bool is_tree = node->type == WLR_SCENE_NODE_TREE;
        if (!node->enabled && node != content && !(is_content && is_tree)) {
            continue;
        }
        if (is_tree) {
            struct wlr_scene_tree *copy = wlr_scene_tree_create(to);
            if (copy) {
                wlr_scene_node_set_position(&copy->node, node->x, node->y);
                copy_tree(wlr_scene_tree_from_node(node), copy, is_content ? node : content);
            }
        } else if (node->type == WLR_SCENE_NODE_BUFFER) {
            copy_buffer(wlr_scene_buffer_from_node(node), to);
        }
    }
}

/// A copy of a tree over it, or NULL when nothing of it shows.
static struct wlr_scene_tree *copy_create(struct wlr_scene_tree *tree, struct wlr_scene_node *content) {
    struct wlr_scene_tree *copy = wlr_scene_tree_create(tree->node.parent);
    if (!copy) {
        return NULL;
    }
    wlr_scene_node_set_position(&copy->node, tree->node.x, tree->node.y);
    wlr_scene_node_place_above(&copy->node, &tree->node);
    copy_tree(tree, copy, content);
    return copy;
}

void cwl_toplevel_fade_out(CWLToplevel *toplevel) {
    CWLServer *server = toplevel->server;
    int x, y;
    // Not a minimized window, or one of another space.
    if (!server->effects || server->locked || server->expose || !toplevel->content_tree ||
        !wlr_scene_node_coords(&toplevel->scene_tree->node, &x, &y)) {
        return;
    }
    struct wlr_scene_tree *copy = copy_create(toplevel->scene_tree, &toplevel->content_tree->node);
    if (!copy) {
        return;
    }
    struct cwl_fade *fade = fade_create(server, copy);
    if (!fade) {
        wlr_scene_node_destroy(&copy->node);
        return;
    }
    fade->is_copy = true;
    fade->shrinks = toplevel->content_width > 0 && toplevel->content_height > 0 && !toplevel->fullscreen;
    if (fade->shrinks) {
        struct wlr_box frame = { 0, 0, toplevel->content_width, toplevel->content_height };
        if (toplevel->title_bar) {
            frame.x = toplevel->title_bar->node.x;
            frame.y = toplevel->title_bar->node.y;
            frame.height += toplevel->title_bar_height;
        }
        fade->shrinks = cwl_snapshot_take_tree(&fade->snapshot, copy, &frame);
    }
}

#ifdef CACAO_SCENEFX
/// Keeps the first buffer of a tree, which for a surface is its own.
static void first_buffer(struct wlr_scene_buffer *buffer, int sx, int sy, void *data) {
    struct wlr_scene_buffer **first = data;
    if (!*first) {
        *first = buffer;
    }
}
#endif

void cwl_layer_surface_fade_out(struct cwl_layer_surface *surface) {
    CWLServer *server = surface->server;
    struct wlr_scene_tree *tree = surface->scene->tree;
    if (!server->effects || server->locked) {
        return;
    }
    struct wlr_scene_tree *copy = copy_create(tree, &tree->node);
    if (!copy) {
        return;
    }
#ifdef CACAO_SCENEFX
    // And the blur behind it, where what's left of it is.
    struct wlr_scene_buffer *buffer = NULL;
    wlr_scene_node_for_each_buffer(&copy->node, first_buffer, &buffer);
    if (buffer && surface->blur && surface->blur->node.enabled) {
        struct wlr_scene_blur *blur = wlr_scene_blur_create(copy, surface->blur->width, surface->blur->height);
        if (blur) {
            wlr_scene_node_lower_to_bottom(&blur->node);
            wlr_scene_blur_set_transparency_mask_source(blur, buffer);
        }
    }
#endif
    struct cwl_fade *fade = fade_create(server, copy);
    if (!fade) {
        wlr_scene_node_destroy(&copy->node);
        return;
    }
    fade->is_copy = true;
}

bool cwl_layer_surface_fades(struct cwl_layer_surface *surface) {
    // Not the bars and the desktop, which are always there, nor the app
    // switcher, which is wanted at once.
    static const char *const namespaces[] = {
        "cacao-apps", "cacao-level", "cacao-notification", "cacao-dialog",
    };
    const char *namespace = surface->layer_surface->namespace;
    for (size_t i = 0; namespace && i < sizeof(namespaces) / sizeof(namespaces[0]); i++) {
        if (strcmp(namespace, namespaces[i]) == 0) {
            return true;
        }
    }
    return false;
}

#endif
