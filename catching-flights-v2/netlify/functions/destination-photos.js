exports.handler = async (event) => {
  const key = process.env.UNSPLASH_ACCESS_KEY;

  if (!key) {
    return {
      statusCode: 503,
      body: JSON.stringify({
        error: "Unsplash not configured"
      })
    };
  }

  const q = String(
    event.queryStringParameters?.q || ""
  ).trim().slice(0, 120);

  if (!q) {
    return {
      statusCode: 400,
      body: JSON.stringify({
        error: "Missing destination"
      })
    };
  }

  try {
    const response = await fetch(
      "https://api.unsplash.com/search/photos?per_page=9&orientation=landscape&query=" +
      encodeURIComponent(q),
      {
        headers: {
          Authorization: "Client-ID " + key.trim(),
          "Accept-Version": "v1"
        }
      }
    );

    if (!response.ok) {
      console.error(
        "Unsplash API request failed:",
        response.status,
        response.statusText
      );

      return {
        statusCode: 502,
        headers: {
          "Content-Type": "application/json"
        },
        body: JSON.stringify({
          error: "Unsplash API request failed",
          providerStatus: response.status
        })
      };
    }

    const data = await response.json();

    const photos = (data.results || [])
      .map(x => ({
        id: x.id,
        url: x.urls?.regular,
        thumb: x.urls?.small,
        alt: x.alt_description || "",
        photographer: x.user?.name || "Unsplash photographer",
        photographerUrl:
          (x.user?.links?.html || "https://unsplash.com") +
          "?utm_source=catching_flights&utm_medium=referral"
      }))
      .filter(x => x.url);

    return {
      statusCode: 200,
      headers: {
        "Content-Type": "application/json",
        "Cache-Control": "public, max-age=3600"
      },
      body: JSON.stringify({ photos })
    };

  } catch (error) {
    console.error("Photo lookup failed:", error);

    return {
      statusCode: 502,
      headers: {
        "Content-Type": "application/json"
      },
      body: JSON.stringify({
        error: "Photo lookup failed"
      })
    };
  }
};
