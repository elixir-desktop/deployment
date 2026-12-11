defmodule Desktop.Deployment.Package do
  @moduledoc false
  alias Desktop.Deployment.Package
  import Desktop.Deployment.Tooling
  require Logger

  defstruct name: "ElixirApp",
            name_long: "The Elixir App",
            company: "Elixir",
            description: "An Elixir App for Dekstop",
            description_long: "An Elixir App for Desktop powered by Phoenix LiveView",
            icon: "priv/icon.png",
            # Optional PNG (or other image) for the native host splash on
            # Windows host-first. Copied beside the host as splash.png and
            # referenced from [ui] splash_icon in the generated ini. When nil,
            # the host falls back to the PE/module icon.
            splash_icon: nil,
            # https://developer.gnome.org/menu-spec/#additional-category-registry
            category_gnome: "GNOME;GTK;Office;",
            category_macos: "public.app-category.productivity",
            identifier: "io.elixirdesktop.app",
            # additional ELIXIR_ERL_OPTIONS for boot
            elixir_erl_options: "",
            # additional ENV variables for boot
            env: %{},
            # import options
            import_inofitywait: false,
            # macOS .app layout:
            # :host_first — native host binary in Contents/MacOS, Mix release under
            #              Contents/Resources/<release_subdir>/ (e.g. beam/)
            # :release_first — Mix release under Contents/Resources/, optional MacOS/run
            macos_layout: :host_first,
            # Windows NSIS $INSTDIR layout:
            # :host_first — native host exe + ini at package root, Mix release under
            #              <release_subdir>/ (e.g. beam/); no run.vbs/heart
            # :release_first — flat Mix release with run.vbs/run.bat + heart (legacy wx)
            windows_layout: :host_first,
            # Linux .run layout:
            # :host_first — wrapper script + native host + ini at root, Mix release under
            #              <release_subdir>/ (e.g. beam/)
            # :release_first — flat Mix release with wrapper + heart (legacy wx)
            linux_layout: :host_first,
            # Single-instance host mode (:single | :multi | nil -> defaults to :single for host_first)
            instances: nil,
            # Relative path under the release app (e.g. "priv/recovery.exs") for host startup recovery
            recovery_script: nil,
            # Absolute path to the native host binary (host_first). Prefer
            # package.host_binary or DESKTOP_HOST_BINARY; otherwise any Mix dep that
            # ships priv/native/macos/<exe> or priv/native/windows/<exe>.exe is
            # discovered by convention.
            host_binary: nil,
            # Basename to install as MacOS/<name> or <name>.exe at package root
            # (defaults to host basename)
            host_executable: nil,
            # Subdirectory for the Mix release under Resources/ (macOS) or package
            # root (Windows) when using host_first
            release_subdir: "beam",
            # OTP app name written into the host config for starting the release
            beam_app_name: nil,
            microphone_usage:
              "This app may use the microphone for calls and voice features inside the app.",
            camera_usage:
              "This app may use the camera for calls and video features inside the app.",
            # defined during the process
            app_name: nil,
            release: nil,
            priv: %{},
            schemes: []

  def copy_extra_files(%Package{release: %Mix.Release{path: rel_path, version: vsn} = rel} = pkg) do
    vm_args = toolpath("rel/vm.args.eex")
    content = eval_eex(vm_args, rel, pkg)
    vm_args_out = Path.join([rel_path, "releases", vsn, "vm.args"])
    File.write!(vm_args_out, content)

    append_host_first_env(os(), pkg, rel_path, vsn)
    copy_extra_files(os(), pkg)
  end

  @doc false
  def append_host_first_env(
        Linux,
        %Package{linux_layout: :host_first, elixir_erl_options: opts},
        rel_path,
        vsn
      ) do
    env_sh = Path.join([rel_path, "releases", vsn, "env.sh"])
    extra = if is_binary(opts) and opts != "", do: " #{opts}", else: ""

    append = """

    ulimit -n 10000 2>/dev/null || true
    export ERL_EPMD_ADDRESS=127.0.0.1
    export ELIXIR_ERL_OPTIONS="+sssdio 128 +sbwt none +sbwtdcpu none +sbwtdio none +scl false +swct lazy +swt high +swtdcpu high +swtdio high -kernel inet_dist_use_interface {127,0,0,1}#{extra} "
    """

    File.write!(env_sh, File.read!(env_sh) <> append)
    :ok
  end

  def append_host_first_env(
        MacOS,
        %Package{macos_layout: :host_first, elixir_erl_options: opts},
        rel_path,
        vsn
      )
      when is_binary(opts) and opts != "" do
    env_sh = Path.join([rel_path, "releases", vsn, "env.sh"])

    append = """

    export ELIXIR_ERL_OPTIONS="+sssdio 128 +sbwt none +sbwtdcpu none +sbwtdio none +scl false +swct lazy +swt high +swtdcpu high +swtdio high -kernel inet_dist_use_interface {127,0,0,1} #{opts} "
    """

    File.write!(env_sh, File.read!(env_sh) <> append)
    :ok
  end

  def append_host_first_env(_, _, _, _), do: :ok

  # ImageMagick 7.1.2 exits 1 for `magick convert`. `magick` reads the image
  # before `-resize`. An option before the image is a v6 `convert` habit.
  def write_windows_icon!(src, dst \\ "icon.ico") do
    run_magick!([src, "-resize", "64x64", dst])
  end

  def write_splash_png!(src, dst \\ "splash.png") do
    run_magick!([
      "-size",
      "128x128",
      "xc:#dcdcdc",
      src,
      "-resize",
      "128x128",
      "-gravity",
      "center",
      "-compose",
      "over",
      "-composite",
      dst
    ])
  end

  defp run_magick!(args), do: cmd!("magick", args)

  defp copy_extra_files(
         Windows,
         %Package{release: %Mix.Release{path: rel_path, version: vsn} = rel} = pkg
       ) do
    # Windows renaming exectuable
    [erl] = wildcard(rel, "**/erl.exe")
    new_name = Path.join(Path.dirname(erl), pkg.name <> ".exe")
    File.rename!(erl, new_name)

    # Updating icon
    write_windows_icon!(pkg.icon)

    priv_import!(pkg, "icon.ico", strip: false)

    maybe_import_splash_icon!(pkg)

    icon = Path.join(priv(pkg), "icon.ico")
    content = eval_eex(toolpath("rel/win32/app.exe.manifest.eex"), rel, pkg)
    build_root = Path.join([rel_path, "..", ".."]) |> Path.expand()
    File.write!(Path.join(build_root, "app.exe.manifest"), content)

    maybe_sync_windows_erl_env_file(pkg, rel, new_name)

    info = windows_version_info_args(pkg, windows_file_version(vsn), vsn)

    [beam] = wildcard(rel, "**/beam.smp.dll")
    [erlexec] = wildcard(rel, "**/erlexec.dll")

    for bin <- [new_name, beam, erlexec] do
      # Unsafe binary removal of "Erlang", needs same length!
      file_replace(bin, "Erlang", binary_part(pkg.name <> <<0, 0, 0, 0, 0, 0>>, 0, 6))

      :ok =
        Mix.Tasks.Pe.Update.run(windows_pe_update_args(pkg, icon, build_root) ++ info ++ [bin])
    end

    [elixir] = wildcard(rel, "**/elixir.bat")
    file_replace(elixir, "werl.exe", pkg.name <> ".exe")
    file_replace(elixir, "erl.exe", pkg.name <> ".exe")
    pkg = %{pkg | priv: Map.put(pkg.priv, :executable_name, pkg.name <> ".exe")}

    redistributables = %{
      "MicrosoftEdgeWebview2Setup.exe" => "https://go.microsoft.com/fwlink/p/?LinkId=2124703",
      "vcredist_x64.exe" => "https://aka.ms/vs/17/release/vc_redist.x64.exe"
    }

    for {redist, url} <- redistributables do
      if not File.exists?(redist) do
        download_file(redist, url)
      end

      base_import!(rel, redist)
    end

    # Windows has wxwidgets & openssl statically linked
    # dll_import!(rel, "C:\\msys64\\mingw64\\bin\\libgmp-10.dll")

    wildcard(rel, "**/*.so")
    |> Enum.each(fn name ->
      new_name = Path.join(Path.dirname(name), Path.basename(name, ".so") <> ".dll")
      File.rename!(name, new_name)
    end)

    # Removing pdb files
    for name <- wildcard(rel, "**/*.pdb") do
      File.rm!(name)
    end

    # :release_first uses run.vbs/run.bat + heart; :host_first owns the process.
    pkg =
      if pkg.windows_layout == :release_first do
        cp!(toolpath("rel/win32/run.vbs"), rel_path)
        content = eval_eex(toolpath("rel/win32/run.bat.eex"), rel, pkg)
        File.write!(Path.join(rel_path, "run.bat"), content)
        pkg
      else
        pkg
      end

    pkg
  end

  # Release-first embeds boot/heart flags in `<name>.exe.env` so the renamed
  # erl can be launched directly. Host-first starts via `bin/<app>.bat`, which
  # already passes `-boot`; writing those same flags into `.env` makes OTP
  # exit immediately with "Conflicting -boot options" and the GUI host looks
  # like a no-op click. Also remove any leftover `.env` from a prior build.
  defp maybe_import_splash_icon!(%Package{splash_icon: nil}), do: :ok
  defp maybe_import_splash_icon!(%Package{splash_icon: ""}), do: :ok

  defp maybe_import_splash_icon!(%Package{splash_icon: path} = pkg) when is_binary(path) do
    unless File.exists?(path) do
      raise "package.splash_icon not found: #{path}"
    end

    # Bake onto the splash window gray (#dcdcdc) at the draw size (128) so
    # transparent gutters cannot show as vertical bands on the host UI.
    # Force-overwrite: Mix :assemble may already have copied priv/splash.png
    # into the release, and priv_import! skips existing files.
    write_splash_png!(path)

    dst = Path.join(priv(pkg), "splash.png")
    File.mkdir_p!(priv(pkg))
    File.cp!("splash.png", dst)
    :ok
  end

  defp maybe_sync_windows_erl_env_file(%Package{windows_layout: :host_first}, _, new_name) do
    File.rm(new_name <> ".env")
  end

  defp maybe_sync_windows_erl_env_file(%Package{} = pkg, rel, new_name) do
    env_file = new_name <> ".env"

    if File.exists?("rel/win32/app.env.eex") do
      content = eval_eex("rel/win32/app.env.eex", rel, pkg)
      File.write!(env_file, content)
    end
  end

  def windows_file_version(vsn) do
    case System.cmd("git", ["describe", "--tags", "--always"]) do
      {described, 0} -> String.trim(described)
      _ -> vsn
    end
  end

  # Host and BEAM share FileDescription/ProductName = name_long so Task Manager
  # shows one product label when both also share AppUserModelID (identifier).
  # Shell_NotifyIcon toasts attribute to the host process's FileDescription.
  def windows_version_info_args(pkg, file_version, product_version) do
    long_name = pkg.name_long || pkg.name

    version_info_args(pkg, file_version, product_version, %{
      "FileDescription" => long_name,
      "ProductName" => long_name
    })
  end

  def host_version_info_args(pkg, file_version, product_version) do
    windows_version_info_args(pkg, file_version, product_version)
  end

  defp version_info_args(pkg, file_version, product_version, overrides) do
    %{
      "CompanyName" => pkg.company,
      "FileDescription" => pkg.description,
      "FileVersion" => file_version,
      "LegalCopyright" => "#{pkg.company}. All rights reserved.",
      "ProductName" => pkg.name,
      "ProductVersion" => product_version
    }
    |> Map.merge(overrides)
    |> Enum.flat_map(fn {key, value} -> ["--set-info", key, value] end)
  end

  # Host-first: keep the CUI subsystem so OTP 26's user/logger get a console when
  # DesktopWebView spawns the release (GUI subsystem causes nouser / invalid handle).
  # Release-first: mark GUI so launching erl.exe does not flash a console window.
  defp windows_pe_update_args(%Package{windows_layout: :host_first}, icon, build_root) do
    ["--set-icon", icon, "--set-manifest", Path.join(build_root, "app.exe.manifest")]
  end

  defp windows_pe_update_args(_pkg, icon, build_root) do
    [
      "--set-icon",
      icon,
      "--set-subsystem",
      "IMAGE_SUBSYSTEM_WINDOWS_GUI",
      "--set-manifest",
      Path.join(build_root, "app.exe.manifest")
    ]
  end

  defp copy_extra_files(os, %Package{release: %Mix.Release{} = rel} = pkg)
       when os == Linux or os == MacOS do
    [beam] = wildcard(rel, "**/beam.smp")
    # Chaning emulator name
    [erl] = wildcard(rel, "**/bin/erl")
    file_replace(erl, "EMU=beam", "EMU=#{pkg.name}")

    # Trying to remove .smp ending
    # unsafe binary editing (confirmed to work on 23.x)
    [erlexec] = wildcard(rel, "**/bin/erlexec")
    file_replace(erlexec, ".smp", <<0, 0, 0, 0>>)

    # Figuring out the result of our edits
    # and renaming beam
    System.put_env("EMU", pkg.name)
    name = cmd!(erlexec, ["-emu_name_exit"])
    pkg = %{pkg | priv: Map.put(pkg.priv, :executable_name, name)}

    # Unsafe binary removal of "Erlang", needs same length!
    file_replace(beam, "Erlang", binary_part(pkg.name <> <<0, 0, 0, 0, 0, 0>>, 0, 6))
    strip_symbols(beam)
    File.rename!(beam, Path.join(Path.dirname(beam), name))

    if os == Linux do
      Package.Linux.import_extra_files(pkg)
    else
      Package.MacOS.import_extra_files(pkg)
    end
  end

  def create_installer(%Package{} = pkg) do
    case os() do
      MacOS -> Package.MacOS.release(pkg)
      Linux -> Package.Linux.release(pkg)
      Windows -> Package.Windows.release(pkg)
    end
  end

  def win32_codesign(signfun, root) do
    exceptions = [
      "msvcr120.dll",
      "msvcp120.dll",
      "webview2loader.dll",
      "vcruntime140_clr0400.dll",
      "microsoftedgewebview2setup.exe",
      "vcredist_x64.exe"
    ]

    to_sign =
      (wildcard(root, "**/*.exe") ++ wildcard(root, "**/*.dll"))
      |> Enum.reject(fn filename -> String.downcase(Path.basename(filename)) in exceptions end)

    File.write!("codesign.log", Enum.join(to_sign, "\n"))

    for file <- to_sign do
      signfun.(file)
    end
  end

  def win32_sign_function(%Package{name: name, name_long: name_long}) do
    app_name = name_long || name
    cert_path = Path.absname(System.get_env("WIN32_CERTIFICATE_PATH", "rel/win32/app_cert.pem"))
    key_path = Path.absname(System.get_env("WIN32_KEY_PATH", "rel/win32/app_key.pem"))

    token = System.get_env("WIN32_SAFENET_TOKEN")
    pass = System.get_env("WIN32_KEY_PASS")

    signfun =
      cond do
        pass != nil -> &win32_certificate_sign(app_name, cert_path, key_path, pass, &1)
        token != nil -> &win32_keyfob_sign(app_name, cert_path, token, &1)
        true -> nil
      end

    if signfun != nil do
      fn filename ->
        IO.puts("Signing #{filename}")
        signfun.(filename)
        File.rename!("#{filename}.tmp", filename)
        # There is a funny comment about waiting between signing requests
        # on the official microsoft docs, so we're doing that here.
        Process.sleep(5_000)
      end
    end
  end

  def win32_certificate_sign(app_name, cert_path, key_path, pass, filename) do
    # app.pem from sectigo cert `openssl x509 -in app_cert.p12 -inform DER -out app_cert.pem`
    # app_key.pem from sectigo
    cmd!("osslsigncode", [
      "sign",
      "-certs",
      cert_path,
      "-key",
      key_path,
      "-pass",
      pass,
      "-n",
      app_name,
      "-t",
      "https://timestamp.sectigo.com",
      "-in",
      filename,
      "-out",
      "#{filename}.tmp"
    ])
  end

  def win32_keyfob_sign(app_name, cert_path, token, filename) do
    # pkcs11.so from  https://github.com/OpenSC/libp11.git @ b02940e7dcde8026a3e120fdf42921b06e8f9ee9
    # libeToken.so.10 from https://support.globalsign.com/ssl/ssl-certificates-installation/safenet-drivers
    # app.der from `pkcs11-tool --module /usr/lib/libeToken.so --id 0ff482e6569909c51ef69aabe88c659e89c32a27 --read-object --type cert --output-file app.der`
    # app.pem from `openssl x509 -in app.der -inform DER -out app.pem`
    cmd!(
      "osslsigncode",
      [
        "sign",
        "-verbose",
        "-pkcs11engine",
        "#{System.user_home!()}/projects/libp11/src/.libs/pkcs11.so",
        "-pkcs11module",
        "/usr/lib/libeToken.so.10",
        "-h",
        "sha256",
        "-n",
        app_name,
        "-t",
        "https://timestamp.sectigo.com",
        "-certs",
        cert_path,
        "-pass",
        token,
        "-in",
        filename,
        "-out",
        "#{filename}.tmp"
      ]
    )
  end

  def toolpath(name) do
    if File.exists?(name) do
      Path.absname(name)
    else
      base = Mix.Project.deps_paths()[:desktop_deployment]
      path = Path.absname(Path.join(base, name))

      if not File.exists?(path) do
        raise "Tool #{name} not found"
      end

      path
    end
  end
end
