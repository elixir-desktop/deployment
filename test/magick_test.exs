defmodule Desktop.Deployment.MagickTest do
  use ExUnit.Case, async: false

  # 2x2 red PNG. A square source becomes 64x64 under `-resize 64x64`.
  @png_b64 "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEElEQVR4nGP4z8AARAwQCgAf7gP9i18U1AAAAABJRU5ErkJggg=="

  alias Desktop.Deployment.Package

  test "windows icon resize writes a 64x64 ico" do
    in_tmp(fn dir ->
      src = Path.join(dir, "icon.png")
      dst = Path.join(dir, "icon.ico")
      File.write!(src, Base.decode64!(@png_b64))

      Package.write_windows_icon!(src, dst)

      assert ico?(File.read!(dst))
      assert identify(dst) == "64x64"
    end)
  end

  test "splash composite writes a 128x128 png" do
    in_tmp(fn dir ->
      src = Path.join(dir, "icon.png")
      dst = Path.join(dir, "splash.png")
      File.write!(src, Base.decode64!(@png_b64))

      Package.write_splash_png!(src, dst)

      assert String.starts_with?(File.read!(dst), <<0x89, "PNG">>)
      assert identify(dst) == "128x128"
    end)
  end

  defp in_tmp(fun) do
    dir =
      Path.join(
        System.tmp_dir!(),
        "desktop_deployment_magick_#{System.unique_integer([:positive])}"
      )

    File.mkdir_p!(dir)

    try do
      fun.(dir)
    after
      File.rm_rf!(dir)
    end
  end

  defp ico?(<<0, 0, 1, 0, _::binary>>), do: true
  defp ico?(_), do: false

  defp identify(path) do
    {out, 0} = System.cmd("magick", ["identify", "-format", "%wx%h", path])
    String.trim(out)
  end
end
