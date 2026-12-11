defmodule Desktop.Deployment.LinuxHostFirstTest do
  use ExUnit.Case, async: false

  alias Desktop.Deployment.Package
  alias Desktop.Deployment.Package.Linux, as: LinuxPkg
  alias Desktop.Deployment.Tooling

  test "host_ini_content emits single-instance, recovery_script, and [linux] app_id" do
    rel = %Mix.Release{name: :ddrive, version: "1.22.21", path: "/tmp/ddrive"}

    pkg = %Package{
      name: "dDrive",
      app_name: :ddrive,
      identifier: "io.diode.ddrive",
      linux_layout: :host_first,
      recovery_script: "priv/recovery.exs",
      release: rel
    }

    ini = LinuxPkg.host_ini_content(pkg)

    assert ini =~ "[beam]\npath = beam\napp_name = ddrive\nargs = start\nworking_dir = beam"
    assert ini =~ "instances = single"
    assert ini =~ "instance_id = io.diode.ddrive"
    assert ini =~ "recovery_script = beam/lib/ddrive-1.22.21/priv/recovery.exs"
    assert ini =~ "[linux]\napp_id = dDrive"
  end

  test "host_ini_content respects instances: :multi and omits recovery_script when nil" do
    rel = %Mix.Release{name: :myapp, version: "1.0.0", path: "/tmp/myapp"}

    pkg = %Package{
      name: "MyApp",
      app_name: :myapp,
      identifier: "io.myapp.app",
      instances: :multi,
      recovery_script: nil,
      release: rel
    }

    ini = LinuxPkg.host_ini_content(pkg)
    assert ini =~ "instances = multi"
    refute ini =~ "recovery_script"
  end

  test "webkit_redirections includes both /lib and /usr/lib aliases" do
    red =
      LinuxPkg.webkit_redirections(
        "/lib/x86_64-linux-gnu",
        "webkit2gtk-4.0",
        "$RELEASE_ROOT/lib/myapp-1.0.0/priv/libwebkit2gtk/"
      )

    assert red ==
             "/lib/x86_64-linux-gnu/webkit2gtk-4.0/=$RELEASE_ROOT/lib/myapp-1.0.0/priv/libwebkit2gtk/;" <>
               "/usr/lib/x86_64-linux-gnu/webkit2gtk-4.0/=$RELEASE_ROOT/lib/myapp-1.0.0/priv/libwebkit2gtk/"
  end

  test "host_run.eex unsets host LD vars first and preloads libredirector only on host exec" do
    rel = %Mix.Release{name: :myapp, version: "1.2.3", path: "/tmp/myapp"}

    pkg = %Package{
      name: "MyApp",
      app_name: :myapp,
      release: rel,
      env: %{"REDIRECTIONS" => "/usr/lib/x86_64-linux-gnu/webkit2gtk-4.0/=$RELEASE_ROOT/priv/"},
      priv: %{host_executable: "DesktopWebView", linux_layout: :host_first}
    }

    rendered = Tooling.eval_eex("rel/linux/host_run.eex", rel, pkg)

    assert rendered =~ "unset LD_LIBRARY_PATH LD_PRELOAD"
    assert rendered =~ "ulimit -n 10000 2>/dev/null || true"
    {unset_pos, _} = :binary.match(rendered, "unset LD_LIBRARY_PATH LD_PRELOAD")
    {dirname_pos, _} = :binary.match(rendered, "dirname \"$0\"")
    assert unset_pos < dirname_pos

    assert rendered =~ ~s(RELEASE_ROOT="$ROOT/beam")
    assert rendered =~ ~s(PRIV="$RELEASE_ROOT/lib/myapp-1.2.3/priv")
    assert rendered =~ ~s(export GIO_MODULE_DIR="$PRIV/gio/modules")
    assert rendered =~ ~s(export GDK_PIXBUF_MODULE_FILE="$PRIV/pixbuf.cache")
    assert rendered =~ ~s(export GTK_IM_MODULE_FILE="$PRIV/immodules.cache")

    assert rendered =~
             ~s(export REDIRECTIONS="/usr/lib/x86_64-linux-gnu/webkit2gtk-4.0/=$RELEASE_ROOT/priv/")

    assert rendered =~
             ~s(exec env LD_PRELOAD="$PRIV/libredirector.so" "$ROOT/DesktopWebView" "$@")
  end

  test "install.eex host_first cleans beam and legacy dirs, rewrites caches, and writes desktop entry" do
    rel = %Mix.Release{name: :myapp, version: "1.2.3", path: "/tmp/myapp"}

    pkg = %Package{
      name: "MyApp",
      name_long: "My App",
      description: "Desc",
      description_long: "Long Desc",
      icon: "priv/icon.png",
      category_gnome: "GNOME;GTK;",
      schemes: ["myapp"],
      app_name: :myapp,
      release: rel,
      priv: %{linux_layout: :host_first, host_executable: "DesktopWebView"}
    }

    rendered = Tooling.eval_eex("rel/linux/install.eex", rel, pkg)

    assert rendered =~
             ~s(rm -rf "$INSTALL_DIR/beam/lib" "$INSTALL_DIR/beam"/erts-* "$INSTALL_DIR/beam/releases/1.2.3")

    assert rendered =~ ~s(rm -rf "$INSTALL_DIR/lib" "$INSTALL_DIR"/erts-* "$INSTALL_DIR/releases")
    assert rendered =~ ~s(Exec=%ROOTDIR%/MyApp %U)
    assert rendered =~ ~s(Icon=%ROOTDIR%/beam/lib/myapp-1.2.3/priv/icon.png)
    assert rendered =~ ~s(StartupWMClass=MyApp)
    assert rendered =~ "SingleMainWindow=true\nCategories="
    assert rendered =~ ~s(nohup "$INSTALL_DIR/$APP_NAME" >/dev/null 2>&1 &)
    assert rendered =~ ~s(sed -i "s^\\"$REL_PRIV/^\\"$PRIV_DIR/^g" "$cache")
  end

  test "install.eex omits SingleMainWindow when instances is multi" do
    rel = %Mix.Release{name: :myapp, version: "1.2.3", path: "/tmp/myapp"}

    base = %Package{
      name: "MyApp",
      name_long: "My App",
      description: "Desc",
      description_long: "Long Desc",
      icon: "priv/icon.png",
      category_gnome: "GNOME;GTK;",
      schemes: ["myapp"],
      app_name: :myapp,
      instances: :multi,
      release: rel
    }

    host = %{base | priv: %{linux_layout: :host_first, host_executable: "DesktopWebView"}}
    host_script = Tooling.eval_eex("rel/linux/install.eex", rel, host)
    assert host_script =~ ~s(StartupWMClass=MyApp)
    refute host_script =~ "SingleMainWindow"

    release_script = Tooling.eval_eex("rel/linux/install.eex", rel, base)
    assert release_script =~ ~s(StartupWMClass=MyApp)
    assert release_script =~ ~s(Exec=%ROOTDIR%/MyApp daemon -- %U)
    refute release_script =~ "SingleMainWindow"
  end

  test "resolve_host_binary! honors DESKTOP_HOST_BINARY" do
    dir = tmp_dir("host_bin")
    on_exit(fn -> File.rm_rf!(dir) end)
    bin = Path.join(dir, "DesktopWebView")
    File.write!(bin, "fake")

    prev = System.get_env("DESKTOP_HOST_BINARY")
    System.put_env("DESKTOP_HOST_BINARY", bin)

    on_exit(fn ->
      if prev,
        do: System.put_env("DESKTOP_HOST_BINARY", prev),
        else: System.delete_env("DESKTOP_HOST_BINARY")
    end)

    pkg = %Package{name: "MyApp", linux_layout: :host_first}
    assert LinuxPkg.resolve_host_binary!(pkg) == bin
  end

  test "patch_rpaths computes $ORIGIN RUNPATH from package_root host binary into beam/lib/.../priv" do
    root = "/tmp/pkg/MyApp"
    priv = Path.join(root, "beam/lib/myapp-1.0.0/priv")

    assert LinuxPkg.rpath_for(Path.join(root, "DesktopWebView"), priv) ==
             "$ORIGIN:$ORIGIN/beam/lib/myapp-1.0.0/priv"

    assert LinuxPkg.rpath_for(Path.join(priv, "libwebkit2gtk/WebKitWebProcess"), priv) ==
             "$ORIGIN:$ORIGIN/.."
  end

  test "append_host_first_env appends elixir_erl_options on MacOS even with default linux_layout" do
    dir = tmp_dir("macos_env_sh")
    on_exit(fn -> File.rm_rf!(dir) end)

    env_dir = Path.join([dir, "releases", "1.0.0"])
    File.mkdir_p!(env_dir)
    env_sh = Path.join(env_dir, "env.sh")
    File.write!(env_sh, "#!/bin/sh\n")

    pkg = %Package{
      name: "MyApp",
      macos_layout: :host_first,
      elixir_erl_options: "-pa /tmp/update"
    }

    assert pkg.linux_layout == :host_first
    assert :ok = Package.append_host_first_env(MacOS, pkg, dir, "1.0.0")

    written = File.read!(env_sh)
    assert written =~ ~s(export ELIXIR_ERL_OPTIONS=")
    assert written =~ "-pa /tmp/update"
  end

  test "append_host_first_env appends ulimit, ERL_EPMD_ADDRESS, and ELIXIR_ERL_OPTIONS on Linux" do
    dir = tmp_dir("linux_env_sh")
    on_exit(fn -> File.rm_rf!(dir) end)

    env_dir = Path.join([dir, "releases", "1.0.0"])
    File.mkdir_p!(env_dir)
    env_sh = Path.join(env_dir, "env.sh")
    File.write!(env_sh, "#!/bin/sh\n")

    pkg = %Package{
      name: "MyApp",
      linux_layout: :host_first,
      elixir_erl_options: "-pa /tmp/update"
    }

    assert :ok = Package.append_host_first_env(Linux, pkg, dir, "1.0.0")

    written = File.read!(env_sh)
    assert written =~ "ulimit -n 10000 2>/dev/null || true"
    assert written =~ "export ERL_EPMD_ADDRESS=127.0.0.1"
    assert written =~ "-pa /tmp/update"
  end

  defp tmp_dir(name) do
    dir =
      Path.join(
        System.tmp_dir!(),
        "desktop_deployment_hf_#{name}_#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(dir)
    dir
  end
end
