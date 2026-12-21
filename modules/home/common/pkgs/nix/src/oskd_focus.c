#include <errno.h>
#include <poll.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <wayland-client.h>

#include "input-method-unstable-v2-client-protocol.h"

enum request {
  REQUEST_KEEP,
  REQUEST_ACTIVATE,
  REQUEST_DEACTIVATE,
};

struct focus {
  struct wl_display *display;
  struct wl_registry *registry;
  struct wl_seat *seat;
  struct zwp_input_method_manager_v2 *manager;
  struct zwp_input_method_v2 *input_method;
  enum request pending;
  bool active;
  bool activated;
  bool reported;
  bool unavailable;
};

static void fail(const char *message) {
  fprintf(stderr, "oskd-focus: %s\n", message);
  exit(EXIT_FAILURE);
}

static void handle_global(void *data, struct wl_registry *registry, uint32_t name,
                          const char *interface, uint32_t version) {
  struct focus *focus = data;
  (void)version;

  if (strcmp(interface, wl_seat_interface.name) == 0 && focus->seat == NULL) {
    focus->seat = wl_registry_bind(registry, name, &wl_seat_interface, 1);
  } else if (strcmp(interface, zwp_input_method_manager_v2_interface.name) == 0) {
    focus->manager = wl_registry_bind(registry, name, &zwp_input_method_manager_v2_interface, 1);
  }
}

static void handle_global_remove(void *data, struct wl_registry *registry, uint32_t name) {
  (void)data;
  (void)registry;
  (void)name;
}

static const struct wl_registry_listener registry_listener = {
    .global = handle_global,
    .global_remove = handle_global_remove,
};

static void handle_activate(void *data, struct zwp_input_method_v2 *input_method) {
  struct focus *focus = data;
  (void)input_method;

  focus->pending = REQUEST_ACTIVATE;
}

static void handle_deactivate(void *data, struct zwp_input_method_v2 *input_method) {
  struct focus *focus = data;
  (void)input_method;

  focus->pending = REQUEST_DEACTIVATE;
}

static void handle_surrounding_text(void *data, struct zwp_input_method_v2 *input_method,
                                    const char *text, uint32_t cursor, uint32_t anchor) {
  (void)data;
  (void)input_method;
  (void)text;
  (void)cursor;
  (void)anchor;
}

static void handle_text_change_cause(void *data, struct zwp_input_method_v2 *input_method,
                                     uint32_t cause) {
  (void)data;
  (void)input_method;
  (void)cause;
}

static void handle_content_type(void *data, struct zwp_input_method_v2 *input_method, uint32_t hint,
                                uint32_t purpose) {
  (void)data;
  (void)input_method;
  (void)hint;
  (void)purpose;
}

static void apply(struct focus *focus) {
  switch (focus->pending) {
  case REQUEST_ACTIVATE:
    focus->active = true;
    focus->activated = true;
    break;
  case REQUEST_DEACTIVATE:
    focus->active = false;
    break;
  case REQUEST_KEEP:
    break;
  }
  focus->pending = REQUEST_KEEP;
}

static void handle_done(void *data, struct zwp_input_method_v2 *input_method) {
  struct focus *focus = data;
  (void)input_method;

  apply(focus);
}

static void handle_unavailable(void *data, struct zwp_input_method_v2 *input_method) {
  struct focus *focus = data;
  (void)input_method;

  focus->unavailable = true;
  focus->active = false;
}

static const struct zwp_input_method_v2_listener input_method_listener = {
    .activate = handle_activate,
    .deactivate = handle_deactivate,
    .surrounding_text = handle_surrounding_text,
    .text_change_cause = handle_text_change_cause,
    .content_type = handle_content_type,
    .done = handle_done,
    .unavailable = handle_unavailable,
};

// The compositor sends a focus move inside one client as a deactivation and an
// activation in one batch. One line for each batch keeps the keyboard open
// during this move. An activation in the batch is a new focus, which opens the
// keyboard again after the user closed it.
static void report(struct focus *focus) {
  // Hyprland sends no done after the deactivation when a client with an enabled
  // text input disconnects.
  if (focus->pending == REQUEST_DEACTIVATE) {
    apply(focus);
  }

  bool activated = focus->activated;
  focus->activated = false;

  if (focus->active == focus->reported && !(focus->active && activated)) {
    return;
  }

  focus->reported = focus->active;
  puts(focus->active ? "active" : "inactive");
  fflush(stdout);
}

// Returns the problem that stopped the watch, or NULL when the reader of the
// lines is gone.
static const char *watch(struct focus *focus) {
  struct pollfd descriptors[] = {
      {.fd = wl_display_get_fd(focus->display), .events = POLLIN},
      // A pipe without a reader reports POLLERR.
      {.fd = STDOUT_FILENO, .events = 0},
  };

  while (true) {
    if (wl_display_flush(focus->display) < 0 && errno != EAGAIN) {
      return "the connection to the wayland display stopped";
    }
    if (poll(descriptors, 2, -1) < 0) {
      if (errno == EINTR) {
        continue;
      }
      return "cannot poll";
    }
    if (descriptors[1].revents & (POLLERR | POLLHUP)) {
      return NULL;
    }
    if ((descriptors[0].revents & (POLLERR | POLLHUP)) ||
        ((descriptors[0].revents & POLLIN) && wl_display_dispatch(focus->display) < 0)) {
      return "the connection to the wayland display stopped";
    }
    report(focus);
    if (focus->unavailable) {
      return "the input method of the seat is not available";
    }
  }
}

int main(void) {
  struct focus focus = {0};

  focus.display = wl_display_connect(NULL);
  if (focus.display == NULL) {
    fail("cannot connect to the wayland display");
  }

  focus.registry = wl_display_get_registry(focus.display);
  wl_registry_add_listener(focus.registry, &registry_listener, &focus);
  wl_display_roundtrip(focus.display);

  if (focus.manager == NULL) {
    fail("the compositor does not implement zwp_input_method_manager_v2");
  }
  if (focus.seat == NULL) {
    fail("the compositor exposes no wl_seat");
  }

  // Without a keyboard grab, the keys of the virtual keyboard of oskd go to the
  // focused client as before.
  focus.input_method = zwp_input_method_manager_v2_get_input_method(focus.manager, focus.seat);
  zwp_input_method_v2_add_listener(focus.input_method, &input_method_listener, &focus);

  const char *problem = watch(&focus);

  zwp_input_method_v2_destroy(focus.input_method);
  zwp_input_method_manager_v2_destroy(focus.manager);
  wl_seat_destroy(focus.seat);
  wl_registry_destroy(focus.registry);
  wl_display_disconnect(focus.display);

  if (problem != NULL) {
    fail(problem);
  }
  return EXIT_SUCCESS;
}
