/* Unit test for socket watch re-registration on Win32
 *
 * Tests that g_io_add_watch() works correctly when creating a new
 * GIOChannel for an already-connected socket after a previous watch
 * was removed. This pattern is common in event-driven frameworks
 * like Twisted that create fresh IOChannels per watch cycle.
 *
 * The bug: WSAEventSelect's FD_WRITE is edge-triggered on Windows,
 * only firing on connect or WSAEWOULDBLOCK recovery. When a new
 * IOChannel is created for an already-connected socket, FD_WRITE
 * never fires, and the socket appears permanently non-writable.
 *
 * See: https://gitlab.gnome.org/GNOME/glib/-/issues/214
 *      https://gitlab.gnome.org/GNOME/glib/-/issues/40
 *
 * SPDX-License-Identifier: LGPL-2.1-or-later
 */

#include <glib.h>

#ifdef G_OS_WIN32

#include <winsock2.h>
#include <ws2tcpip.h>

typedef struct {
  GMainLoop *loop;
  gboolean   got_event;
  guint      timeout_id;
} TestData;

static gboolean
timeout_cb (gpointer user_data)
{
  TestData *data = user_data;

  data->timeout_id = 0;
  g_main_loop_quit (data->loop);

  return G_SOURCE_REMOVE;
}

static gboolean
out_watch_cb (GIOChannel   *source,
              GIOCondition  condition,
              gpointer      user_data)
{
  TestData *data = user_data;

  if (condition & G_IO_OUT)
    data->got_event = TRUE;

  g_main_loop_quit (data->loop);

  return G_SOURCE_REMOVE;
}

/* Create a connected TCP socket pair via loopback */
static void
create_connected_pair (SOCKET *client_out,
                       SOCKET *server_out)
{
  SOCKET listener, client, server;
  struct sockaddr_in addr;
  int addr_len = sizeof (addr);

  listener = socket (AF_INET, SOCK_STREAM, IPPROTO_TCP);
  g_assert_cmpint (listener, !=, INVALID_SOCKET);

  memset (&addr, 0, sizeof (addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = htonl (INADDR_LOOPBACK);
  addr.sin_port = 0;

  g_assert_cmpint (bind (listener, (struct sockaddr *) &addr, addr_len), ==, 0);
  g_assert_cmpint (getsockname (listener, (struct sockaddr *) &addr, &addr_len), ==, 0);
  g_assert_cmpint (listen (listener, 1), ==, 0);

  client = socket (AF_INET, SOCK_STREAM, IPPROTO_TCP);
  g_assert_cmpint (client, !=, INVALID_SOCKET);
  g_assert_cmpint (connect (client, (struct sockaddr *) &addr, addr_len), ==, 0);

  server = accept (listener, NULL, NULL);
  g_assert_cmpint (server, !=, INVALID_SOCKET);

  closesocket (listener);

  *client_out = client;
  *server_out = server;
}

/* Helper: add a G_IO_OUT watch on a new IOChannel for the given socket,
 * run the main loop, and return whether the event fired before timeout.
 */
static gboolean
wait_for_out_event (SOCKET sock)
{
  GIOChannel *channel;
  TestData data = { 0 };
  guint watch_id;

  channel = g_io_channel_win32_new_socket (sock);
  data.loop = g_main_loop_new (NULL, FALSE);
  data.got_event = FALSE;

  watch_id = g_io_add_watch (channel, G_IO_OUT, out_watch_cb, &data);
  data.timeout_id = g_timeout_add_seconds (3, timeout_cb, &data);

  g_main_loop_run (data.loop);

  if (data.timeout_id != 0)
    g_source_remove (data.timeout_id);

  (void) watch_id;
  g_main_loop_unref (data.loop);
  g_io_channel_unref (channel);

  return data.got_event;
}

/* Test 1: Basic G_IO_OUT event on a connected socket */
static void
test_basic_out_event (void)
{
  SOCKET client, server;

  create_connected_pair (&client, &server);

  g_assert_true (wait_for_out_event (client));

  closesocket (client);
  closesocket (server);
}

/* Test 2: G_IO_OUT with a new IOChannel after previous watch completed.
 *
 * This is the core bug scenario: creating a new GIOChannel for an
 * already-connected socket. The new channel has ever_writable=FALSE
 * and a fresh event handle, so FD_WRITE (edge-triggered) won't fire.
 */
static void
test_reregistration_out_event (void)
{
  SOCKET client, server;

  create_connected_pair (&client, &server);

  /* Phase 1: First watch with fresh IOChannel - should work */
  g_assert_true (wait_for_out_event (client));

  /* Phase 2: New IOChannel on same socket - triggers the bug */
  g_assert_true (wait_for_out_event (client));

  closesocket (client);
  closesocket (server);
}

/* Test 3: Rapid re-registration with new IOChannels (10 cycles) */
static void
test_rapid_reregistration (void)
{
  SOCKET client, server;
  gint i;

  create_connected_pair (&client, &server);

  for (i = 0; i < 10; i++)
    g_assert_true (wait_for_out_event (client));

  closesocket (client);
  closesocket (server);
}

/* Test 4: Re-registration reusing the same IOChannel.
 *
 * This variant keeps the same GIOChannel across watch cycles.
 * The channel retains ever_writable and event state, so the
 * behavior differs from creating new channels each time.
 */
static void
test_reregistration_same_channel (void)
{
  SOCKET client, server;
  GIOChannel *channel;
  gint i;

  create_connected_pair (&client, &server);
  channel = g_io_channel_win32_new_socket (client);

  for (i = 0; i < 5; i++)
    {
      TestData data = { 0 };
      guint watch_id;

      data.loop = g_main_loop_new (NULL, FALSE);
      data.got_event = FALSE;

      watch_id = g_io_add_watch (channel, G_IO_OUT, out_watch_cb, &data);
      data.timeout_id = g_timeout_add_seconds (3, timeout_cb, &data);
      g_main_loop_run (data.loop);

      g_assert_true (data.got_event);

      if (data.timeout_id != 0)
        g_source_remove (data.timeout_id);

      (void) watch_id;
      g_main_loop_unref (data.loop);
    }

  g_io_channel_unref (channel);
  closesocket (client);
  closesocket (server);
}

#endif /* G_OS_WIN32 */

int
main (int   argc,
      char *argv[])
{
  g_test_init (&argc, &argv, NULL);

#ifdef G_OS_WIN32
  {
    WSADATA wsadata;
    if (WSAStartup (MAKEWORD (2, 0), &wsadata) != 0)
      g_error ("Windows Sockets could not be initialized");
  }

  g_test_add_func ("/socket/watch/basic-out-event", test_basic_out_event);
  g_test_add_func ("/socket/watch/reregistration", test_reregistration_out_event);
  g_test_add_func ("/socket/watch/rapid-reregistration", test_rapid_reregistration);
  g_test_add_func ("/socket/watch/reregistration-same-channel", test_reregistration_same_channel);
#endif

  {
    int ret = g_test_run ();

#ifdef G_OS_WIN32
    WSACleanup ();
#endif

    return ret;
  }
}
