import { useState, useEffect } from "react";
import { api } from "../config";
import noImage from "../assets/no-image.png";

export default function Itemcard(props) {
  const [imgError, setImgError] = useState(false);

  useEffect(() => {
    setImgError(false);
  }, [props.image]);

  return (
    <a href={"/find/details/" + props.id} data-aos="fade-up">
      <div className="card">
        <div className="card-img">
          <img
            src={!imgError && props.image ? `${api}/files/${props.image}` : noImage}
            alt={props.title || ""}
            onError={() => setImgError(true)}
          />
        </div>
        <div className="card-desc">
          <h2>{props.title}</h2>
          <p>{props.description}</p>
        </div>
      </div>
    </a>
  );
}
