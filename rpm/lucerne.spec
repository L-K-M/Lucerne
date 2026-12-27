# The .rpm carries the files of the .deb. Scripts/build-rpm.sh passes their
# directory as payload and the version as deb_version; rpmbuild adds the Qt
# and system libraries the program links.
Name:           lucerne
Version:        %{deb_version}
Release:        1
Summary:        ClarisWorks-style word editor
License:        Unlicense
URL:            https://github.com/L-K-M/Lucerne
# Qt loads the SVG icon engine at run time, so rpmbuild cannot see it. Without
# it every toolbar icon of an SVG icon theme stays blank.
Requires:       (qt6-qtsvg or libQt6Svg6)

%description
Lucerne is a word editor in the spirit of ClarisWorks: place images freely on
the page and the text flows around them as you type. Its .luce documents also
open in Lucerne for macOS.

%install
mkdir -p %{buildroot}
cp -a %{payload}/. %{buildroot}/

%files
%{_bindir}/lucerne
%{_datadir}/applications/ch.lkmc.Lucerne.desktop
%{_datadir}/icons/hicolor/*/apps/ch.lkmc.Lucerne.png
%{_datadir}/metainfo/ch.lkmc.Lucerne.metainfo.xml
%{_datadir}/mime/packages/ch.lkmc.Lucerne.xml
