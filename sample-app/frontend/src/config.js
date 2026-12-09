// Backend API (Node/Express) base URL
// Local dev sets REACT_APP_API_URL=http://localhost:8000; CloudFront uses same-origin "".
export const api = process.env.REACT_APP_API_URL ?? "";
