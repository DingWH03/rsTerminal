#ifndef FLUTTER_MY_APPLICATION_H_
#define FLUTTER_MY_APPLICATION_H_

#include <gtk/gtk.h>

G_DECLARE_FINAL_TYPE(MyApplication,
                     my_application,
                     MY,
                     APPLICATION,
                     GtkApplication)

/**
 * my_application_new:
 * @argc: number of command-line arguments
 * @argv: command-line arguments
 *
 * Creates a new Flutter-based application. The standalone editor invocation
 * receives a distinct application id so desktop shells/docks do not conflate
 * it with the main terminal window.
 *
 * Returns: a new #MyApplication.
 */
MyApplication* my_application_new(int argc, char** argv);

#endif  // FLUTTER_MY_APPLICATION_H_
