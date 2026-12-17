{
  inputs,
  config,
  pkgs,
  ...
}: {
  imports = [inputs.ardia.nixosModules.ardia ./nixcord.nix];
  programs.ardia = {
    enable = true;
    package = inputs.ardia.packages.${pkgs.stdenv.hostPlatform.system}.nightly;
    defaultBrowser = true;
    flags = [
      "--enable-features=HeliumMiddleClickAutoscroll,ParallelDownloading"
      "--disable-features=MiddleClickPasteEnabled"
    ];

    config = {
      settings = {
        sidebarSide = "right";
        sidebarWidth = 190;
        addressBar = "sidebar";
        commandBarPlacement = "centred";
        newTabOpens = "commandBar";
        windowButtons = "hidden";
        borderlessMode = true;
        pageFrame = 1;
        showSidebarButton = false;
        showClearButton = false;
        hideToolbarWhileScrolling = true;
        extendWebsiteColor = false;
        adaptiveDarkMode = true;
        elementOutlines = false;
        showTabHoverMenu = false;
        showFullUrlInTabHoverMenu = true;
        suggestCleanUp = false;
        slidingTabHighlight = true;
        balancedTopApps = true;
        fadeUnloadedTabs = true;
        undoReopensClosedTab = true;
        shareTabsAcrossWindows = true;
        openLinksInLittleArdia = false;
        memorySaverMode = "maximum";
        sleepUnusedTabsAfter = "1h";
        unloadProfilesAfter = "5m";
      };
    };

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

    extensions = {
      equicord.path = config.programs.nixcord.browser.finalPackage;
      sponsorBlock.id = "mnjggcdmjocbbbhaepdhchncahnbgone";
      deArrow.id = "enamippconapkdmgfgjchkhakpfinmaj";
      controlPanelForYoutube.id = "lodcanccmfbpjjpnngindkkmiehimile";
      controlPanelForTwitter.id = "kpmjjdhbcfebfjgdnpjagcndoelnidfj";
      alternatePlayer.id = "aojjiodaaogdbbcnbpjnojilccopgcbk;https://edge.microsoft.com/extensionwebstorebase/v1/crx";
      awesomeScreenRecorder.id = "nlipoenfbbikpbjkfpfillcgkoblgpmj";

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
