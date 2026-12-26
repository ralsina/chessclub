(function () {
  // Screenshot tabs
  const tabs = Array.from(document.querySelectorAll("[data-tab]"));
  const panels = Array.from(document.querySelectorAll(".shot-panel"));

  function activateTab(name) {
    tabs.forEach((tab) => {
      const active = tab.dataset.tab === name;
      tab.classList.toggle("is-active", active);
      tab.setAttribute("aria-selected", active ? "true" : "false");
    });
    panels.forEach((panel) => {
      const active = panel.id === `panel-${name}`;
      panel.classList.toggle("is-active", active);
      panel.hidden = !active;
    });
  }

  tabs.forEach((tab) => {
    tab.addEventListener("click", () => activateTab(tab.dataset.tab));
  });

  // Lightbox gallery
  const gallery = [
    {
      src: "assets/img/review.png",
      caption: "Game review: board, evaluation bar, best-move arrow, clock bars, chess.com-style grades, and grounded coach commentary.",
    },
    {
      src: "assets/img/trends.png",
      caption: "Trends: score, accuracy by colour and phase, time-pressure error rate, opening table, worst moments, and coach synthesis.",
    },
    {
      src: "assets/img/picker.png",
      caption: "Games picker: latest Chess.com or Lichess games with date, opponent, outcome badge, time class, and side.",
    },
    {
      src: "assets/img/narrow.png",
      caption: "Responsive narrow layout: board and moves stay side by side, coach moves neatly below.",
    },
  ];

  const lightbox = document.getElementById("lightbox");
  const lightboxImg = document.getElementById("lightbox-img");
  const lightboxCaption = document.getElementById("lightbox-caption");
  const closeBtn = lightbox.querySelector(".lightbox-close");
  const prevBtn = lightbox.querySelector(".lightbox-prev");
  const nextBtn = lightbox.querySelector(".lightbox-next");
  let currentIndex = 0;

  function showSlide(index) {
    currentIndex = (index + gallery.length) % gallery.length;
    const item = gallery[currentIndex];
    lightboxImg.src = item.src;
    lightboxImg.alt = item.caption;
    lightboxCaption.textContent = item.caption;
  }

  function openLightbox(src, caption) {
    const match = gallery.findIndex((item) => item.src === src);
    if (match >= 0) {
      showSlide(match);
    } else {
      lightboxImg.src = src;
      lightboxImg.alt = caption || "";
      lightboxCaption.textContent = caption || "";
    }
    lightbox.hidden = false;
    document.body.style.overflow = "hidden";
    closeBtn.focus();
  }

  function closeLightbox() {
    lightbox.hidden = true;
    document.body.style.overflow = "";
  }

  document.querySelectorAll("[data-shot]").forEach((el) => {
    el.addEventListener("click", () => {
      openLightbox(el.dataset.shot, el.dataset.caption);
    });
  });

  closeBtn.addEventListener("click", closeLightbox);
  prevBtn.addEventListener("click", () => showSlide(currentIndex - 1));
  nextBtn.addEventListener("click", () => showSlide(currentIndex + 1));

  lightbox.addEventListener("click", (event) => {
    if (event.target === lightbox) closeLightbox();
  });

  document.addEventListener("keydown", (event) => {
    if (lightbox.hidden) return;
    if (event.key === "Escape") closeLightbox();
    if (event.key === "ArrowLeft") showSlide(currentIndex - 1);
    if (event.key === "ArrowRight") showSlide(currentIndex + 1);
  });

  // Copy buttons
  document.querySelectorAll(".copy-btn").forEach((btn) => {
    const label = btn.textContent;
    btn.addEventListener("click", async () => {
      const text = btn.dataset.copy;
      try {
        await navigator.clipboard.writeText(text);
        btn.textContent = "Copied";
        setTimeout(() => { btn.textContent = label; }, 1400);
      } catch (_err) {
        btn.textContent = "Failed";
        setTimeout(() => { btn.textContent = label; }, 1400);
      }
    });
  });
})();
