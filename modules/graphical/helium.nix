{
  inputs,
  config,
  ...
}: {
  imports = [inputs.helium.nixosModules.helium ./nixcord.nix];
  programs.browse = {
    enable = true;
    settings = {
      window = "current";
      humanInput = true;
    };
  };
  programs.helium = {
    enable = true;
    defaultBrowser = true;
    flags = [
      "--enable-features=HeliumMiddleClickAutoscroll,ParallelDownloading"
      "--disable-features=MiddleClickPasteEnabled"
    ];

    extraPolicies = {
      "3rdparty".extensions.nngceckbapebfimnlniiiahkandclblb.environment.base = "https://greyxp1.root.sx/vault";
      AutoLaunchProtocolsFromOrigins = [
        {
          allowed_origins = ["https://discord.com"];
          protocol = "mpv-handler";
        }
      ];
      DefaultSearchProviderEnabled = true;
      DefaultSearchProviderName = "Google";
      DefaultSearchProviderSearchURL = "https://www.google.com/search?q={searchTerms}";
      DefaultSearchProviderSuggestURL = "https://www.google.com/complete/search?output=chrome&q={searchTerms}";
    };

    preferences = {
      helium.browser = {
        show_back_button = false;
        show_reload_button = false;
        vertical_right_aligned = true;
        #centered_location_bar = true;
      };

      browser = {
        show_forward_button = false;
        custom_chrome_frame = false;
      };
    };

    extensions = {
      browse = {
        id = "mfnicocicmmlkpjnaffgihfjhdgjkdjg";
        pin = true;
      };
      equicord.path = config.programs.nixcord.browser.finalPackage;
      sponsorBlock.id = "mnjggcdmjocbbbhaepdhchncahnbgone";
      deArrow.id = "enamippconapkdmgfgjchkhakpfinmaj";
      controlPanelForYoutube.id = "lodcanccmfbpjjpnngindkkmiehimile";
      controlPanelForTwitter.id = "kpmjjdhbcfebfjgdnpjagcndoelnidfj";
      alternatePlayer.id = "aojjiodaaogdbbcnbpjnojilccopgcbk;https://edge.microsoft.com/extensionwebstorebase/v1/crx";

      ublock = {
        id = "blockjmkbacgjkknlgpkjjiijinjdanf";
        install = false;
        pin = true;
      };

      bitwarden = {
        id = "nngceckbapebfimnlniiiahkandclblb";
        pin = true;
      };

      raindrop = {
        id = "ldgfbffkinooeloadekpmfoklnobpien";
        pin = true;
      };
    };
  };
}
