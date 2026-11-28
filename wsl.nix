{ lib, ... }: {
  programs.nixvim = {
    plugins.codecompanion.settings = {
      # Direct access to my PC
      adapters.http.extend.llama.env.url = lib.mkForce "http://192.168.176.1:8081";
    };
  };
}
