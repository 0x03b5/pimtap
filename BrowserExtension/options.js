const input = document.querySelector("#name");
chrome.storage.local.get(["name"]).then(({name}) => { input.value = name || ""; });
document.querySelector("form").addEventListener("submit", async event => {
  event.preventDefault();
  await chrome.storage.local.set({name: input.value.trim().slice(0, 40)});
  document.querySelector("output").textContent = "已保存";
});
