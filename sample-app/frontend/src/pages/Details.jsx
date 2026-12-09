import { useState, useEffect, CSSProperties } from "react";
import Navbar from "../components/Navbar";
import CallIcon from "@mui/icons-material/Call";
import EmailIcon from "@mui/icons-material/Email";
import axios from "axios";
import { useParams } from "react-router-dom";
import { api } from "../config";
import HashLoader from "react-spinners/HashLoader";
import noimg from "../assets/no-image.png";

function Details() {
  const [item, setItem] = useState(null);
  const [loading, setLoading] = useState(true);
  const [imgError, setImgError] = useState(false);
  const { id } = useParams();

  const override: CSSProperties = {
    display: "block",
    borderColor: "#fdf004",
    position: "absolute",
    top: "50%",
    left: "50%",
    transform: "translate(-50%,-50%)",
  };

  useEffect(() => {
    setLoading(true);
    setImgError(false);
    axios
      .get(`${api}/item/${id}`)
      .then((res) => {
        setItem(res.data);
        setLoading(false);
      })
      .catch((error) => {
        console.log(error);
        setItem(null);
        setLoading(false);
      });
  }, [id]);

  return (
    <main id="detailspage">
      <Navbar />
      <section>
        {loading ? (
          <HashLoader
            color="#fdf004"
            loading={loading}
            cssOverride={override}
            size={50}
            aria-label="Loading Spinner"
            data-testid="loader"
          />
        ) : !item ? (
          <div className="details-card">
            <p>Item not found.</p>
          </div>
        ) : (
          <div className="details-card">
            <div className="img-container">
              <img
                src={!imgError && item.image ? `${api}/files/${item.image}` : noimg}
                alt={item.title || "Item image"}
                onError={() => setImgError(true)}
              />
            </div>

            <div className="action-container">
              <a href={`tel:${item.phoneno}`}>
                <CallIcon />Call
              </a>
              <a href={`mailto:${item.email}`}>
                <EmailIcon /> Email
              </a>
            </div>
            <h1>{item.title}</h1>
            <div className="details-container">
              <p>Founder</p>
              <p>{item.name}</p>
            </div>

            {/* <div className="details-container">
            <p>Email</p>
            <p>arjuncvinod@mail.com</p>
          </div>
          <div className="details-container">
            <p>Phone</p>
            <p>8494865475</p>
          </div> */}
            <div className="details-container desc">
              {/* <p>Description</p> */}
              <p>{item.description}</p>
            </div>
          </div>
        )}
      </section>
    </main>
  );
}

export default Details;
