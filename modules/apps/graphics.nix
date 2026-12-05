{
  ephemeral.apps = {
    gimp = {
      label = "GIMP";
      category = "Graphics";
      description = "image editor";
      package = "gimp";
    };
    inkscape = {
      label = "Inkscape";
      category = "Graphics";
      description = "vector graphics";
      package = "inkscape";
      fromFlatpak = {
        id = "org.inkscape.Inkscape";
        paths = [ "config/inkscape" ];
      };
    };
    krita = {
      label = "Krita";
      category = "Graphics";
      description = "digital painting";
      package = "krita";
      fromFlatpak = {
        id = "org.kde.krita";
        paths = [
          "config/kritarc"
          "config/kritadisplayrc"
          "data/krita"
        ];
      };
    };
    blender = {
      label = "Blender";
      category = "Graphics";
      description = "3D modelling and animation";
      package = "blender";
    };
    darktable = {
      label = "darktable";
      category = "Graphics";
      description = "raw photo editor";
      package = "darktable";
    };
  };
}
