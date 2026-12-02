#!/usr/bin/env python3
"""HoT Sync for Windows -> MSI, on Linux, with wixl (msitools). Used by the GitHub workflow's "msi" job and by hand:

    python3 tools/windows/make_msi.py BUILD_DIR_OR_ZIP VERSION OUT.msi

BUILD_DIR_OR_ZIP is the Release folder (or the HoTSync-windows-<v>.zip made from it). The MSI installs per machine to
Program Files\\HoT Sync, adds a Start menu entry (a desktop one with DESKTOP_SHORTCUT=1), starts the app after an
interactive install, closes a running HoT Sync before an upgrade or uninstall (no reboot), and upgrades in place
(the UpgradeCode never changes). Sign-in, the app lock and settings live in the user's profile, so they survive
upgrades and an uninstall.

    msiexec /i HoTSync-<v>.msi                       interactive (Start menu, then HoT Sync opens)
    msiexec /i HoTSync-<v>.msi /qn DESKTOP_SHORTCUT=1  silent (Intune, GPO)

wixl supports a subset of WiX 3 and only WARNS about what it ignores, so any warning fails this script.
"""
import os, re, subprocess, sys, tempfile, zipfile
from xml.sax.saxutils import escape, quoteattr

UPGRADE_CODE = "0a47dd58-dde4-4efc-93f2-7971bee73ad0"
EXE = "HoTSync.exe"
VC_RUNTIME = {"msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll"}


def main(src, version, out):
    if not re.fullmatch(r"\d+\.\d+\.\d+", version):
        sys.exit(f"version must be MAJOR.MINOR.PATCH, got {version!r}")
    work = tempfile.mkdtemp(prefix="hotsync-msi-")
    root = src
    if zipfile.is_zipfile(src):
        root = os.path.join(work, "app")
        zipfile.ZipFile(src).extractall(root)
    files = sorted(os.path.relpath(os.path.join(d, f), root).replace(os.sep, "/")
                   for d, _, fs in os.walk(root) for f in fs)
    if EXE not in files:
        sys.exit(f"{EXE} not in {src}")
    missing = VC_RUNTIME - {f.lower() for f in files}
    if missing:   # without them HoT Sync won't start on a PC that lacks the Visual C++ Redistributable
        sys.exit(f"Visual C++ runtime missing from the build: {', '.join(sorted(missing))}")
    icon = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "windows", "runner", "resources", "app_icon.ico")

    # Directory tree + one component per file (wixl derives stable component GUIDs from Guid="*").
    ids = {}
    def ident(prefix, path):
        base = prefix + re.sub(r"[^A-Za-z0-9_.]", "_", path)[-60:]
        i, n = base, 1
        while i in ids.values(): n += 1; i = f"{base}_{n}"
        ids[(prefix, path)] = i
        return i
    tree = {}
    for f in files:
        node = tree
        for part in f.split("/")[:-1]:
            node = node.setdefault(part, {})
        node.setdefault("\0files", []).append(f)
    comps = []
    def emit(node, path, indent):
        xml = []
        for f in node.get("\0files", []):
            cid = ident("c_", f)
            fid = "AppExe" if f == EXE else ident("f_", f)
            comps.append(cid)
            xml.append(f'{indent}<Component Id="{cid}" Guid="*" Win64="yes"><File Id="{fid}" Name={quoteattr(f.split("/")[-1])} '
                       f'Source={quoteattr(os.path.join(root, f))} KeyPath="yes"/></Component>')
        for name, child in sorted((k, v) for k, v in node.items() if k != "\0files"):
            p = f"{path}/{name}" if path else name
            xml.append(f'{indent}<Directory Id="{ident("d_", p)}" Name={quoteattr(name)}>')
            xml += emit(child, p, indent + "  ")
            xml.append(f"{indent}</Directory>")
        return xml
    body = "\n".join(emit(tree, "", "          "))
    comp_refs = "\n".join(f'      <ComponentRef Id="{c}"/>' for c in comps)

    wxs = f"""<?xml version="1.0" encoding="utf-8"?>
<Wix xmlns="http://schemas.microsoft.com/wix/2006/wi">
  <Product Id="*" Name="HoT Sync" Language="1033" Version="{version}" Manufacturer="House of Trae" UpgradeCode="{UPGRADE_CODE}">
    <Package InstallerVersion="500" Compressed="yes" InstallScope="perMachine" Description="HoT Sync {version}"
             Comments="PrivateNexus on your desktop: services, approvals and updates."/>
    <Media Id="1" Cabinet="hotsync.cab" EmbedCab="yes"/>
    <Upgrade Id="{UPGRADE_CODE}">
      <UpgradeVersion Minimum="0.0.0" Maximum="{version}" IncludeMinimum="yes" IncludeMaximum="no" Property="OLDERFOUND"/>
      <UpgradeVersion Minimum="{version}" IncludeMinimum="no" OnlyDetect="yes" Property="NEWERFOUND"/>
    </Upgrade>
    <Condition Message="A newer HoT Sync is already installed.">NOT NEWERFOUND</Condition>
    <Condition Message="HoT Sync needs 64-bit Windows 10 or later.">VersionNT64 AND VersionNT &gt;= 603</Condition>
    <Property Id="DESKTOP_SHORTCUT" Value="0"/>
    <Property Id="ARPPRODUCTICON" Value="AppIcon"/>
    <Property Id="ARPNOMODIFY" Value="1"/>
    <Property Id="ARPNOREPAIR" Value="1"/>
    <Property Id="ARPURLINFOABOUT" Value="https://privatenexus.net"/>
    <Icon Id="AppIcon" SourceFile={quoteattr(icon)}/>
    <Directory Id="TARGETDIR" Name="SourceDir">
      <Directory Id="ProgramFiles64Folder">
        <Directory Id="INSTALLDIR" Name="HoT Sync">
{body}
        </Directory>
      </Directory>
      <Directory Id="ProgramMenuFolder">
        <Component Id="StartMenu" Guid="5b0e1d2a-6c3f-4a8e-9d71-0a47dd58e001" Win64="yes">
          <Shortcut Id="StartMenuShortcut" Name="HoT Sync" Description="PrivateNexus on your desktop" Target="[INSTALLDIR]{EXE}" WorkingDirectory="INSTALLDIR"/>
          <RegistryValue Root="HKLM" Key="Software\\House of Trae\\HoT Sync" Name="StartMenu" Type="integer" Value="1" KeyPath="yes"/>
        </Component>
      </Directory>
      <Directory Id="DesktopFolder">
        <Component Id="Desktop" Guid="5b0e1d2a-6c3f-4a8e-9d71-0a47dd58e002" Win64="yes">
          <Condition>DESKTOP_SHORTCUT = "1"</Condition>
          <Shortcut Id="DesktopShortcut" Name="HoT Sync" Target="[INSTALLDIR]{EXE}" WorkingDirectory="INSTALLDIR"/>
          <RegistryValue Root="HKLM" Key="Software\\House of Trae\\HoT Sync" Name="Desktop" Type="integer" Value="1" KeyPath="yes"/>
        </Component>
      </Directory>
    </Directory>
    <Feature Id="Main" Title="HoT Sync" Level="1">
{comp_refs}
      <ComponentRef Id="StartMenu"/>
      <ComponentRef Id="Desktop"/>
    </Feature>
    <CustomAction Id="SetTaskKill" Property="TASKKILLEXE" Value="[System64Folder]taskkill.exe"/>
    <CustomAction Id="StopApp" Property="TASKKILLEXE" ExeCommand="/F /IM {EXE}" Execute="deferred" Impersonate="no" Return="ignore"/>
    <CustomAction Id="StartApp" FileKey="AppExe" ExeCommand="" Execute="immediate" Impersonate="yes" Return="asyncNoWait"/>
    <InstallExecuteSequence>
      <RemoveExistingProducts After="InstallInitialize"/>
      <Custom Action="SetTaskKill" After="CostFinalize"/>
      <Custom Action="StopApp" Before="RemoveFiles">Installed OR OLDERFOUND</Custom>
      <Custom Action="StartApp" After="InstallFinalize">NOT REMOVE AND UILevel &gt; 2</Custom>
    </InstallExecuteSequence>
  </Product>
</Wix>
"""
    wxs_path = os.path.join(work, "hotsync.wxs")
    open(wxs_path, "w").write(wxs)
    r = subprocess.run(["wixl", "-a", "x64", wxs_path, "-o", out], capture_output=True, text=True)
    if r.returncode != 0 or re.search(r"CRITICAL|no property named|unhandled|not supported", r.stderr):
        sys.stderr.write(r.stderr)
        sys.exit("wixl failed or ignored something (see above)")
    # wixl ignores Secure="yes": DESKTOP_SHORTCUT must reach the elevated part of the install.
    subprocess.run(["msibuild", out, "-q", "UPDATE Property SET Value = 'OLDERFOUND;NEWERFOUND;DESKTOP_SHORTCUT' "
                    "WHERE Property = 'SecureCustomProperties'"], check=True)
    seq = subprocess.run(["msiinfo", "export", out, "InstallExecuteSequence"], capture_output=True, text=True, check=True).stdout
    order = {m.group(1): int(m.group(2)) for m in re.finditer(r"^(\w+)\t[^\t]*\t(\d+)", seq, re.M)}
    assert order["StopApp"] < order["RemoveFiles"] < order["InstallFiles"] < order["InstallFinalize"] < order["StartApp"], order
    print(f"{out}: {len(files)} files, HoT Sync {version}")


if __name__ == "__main__":
    if len(sys.argv) != 4:
        sys.exit(__doc__)
    main(*sys.argv[1:])
