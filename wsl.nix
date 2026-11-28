{
  programs.nixvim = {
    # Direct access to my PC
    plugins.codecompanion.settings.adapters.http.extend.llama.env.url = "http://192.168.176.1:8081";
  };
}
